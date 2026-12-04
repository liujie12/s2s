package com.s2s.server.chat;

import com.s2s.server.chat.dto.LocationSendPayload;
import com.s2s.server.chat.dto.MessageSendRequest;
import com.s2s.server.chat.dto.MessageSendResponse;
import com.s2s.server.chat.entity.ConversationEntity;
import com.s2s.server.chat.entity.ConversationMemberEntity;
import com.s2s.server.chat.entity.MessageEntity;
import com.s2s.server.chat.mapper.ConversationMapper;
import com.s2s.server.chat.mapper.ConversationMemberMapper;
import com.s2s.server.chat.mapper.MessageMapper;
import com.s2s.server.common.constants.ChatLimits;
import com.s2s.server.common.constants.RateLimitThresholds;
import com.s2s.server.common.error.BizException;
import com.s2s.server.common.error.ErrorCode;
import com.s2s.server.common.moderation.SensitiveWordChecker;
import com.s2s.server.post.MediaService;
import com.s2s.server.realtime.RealtimePublisher;
import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * 会话消息发送服务（V30 / 计划 U3）。
 *
 * <p><b>门禁次序</b>（次序本身是规格，不可换序）：维护开关 → 成员校验 → 敏感词 →
 * 会话行加锁 → 未回复额度。前两步拒绝「不该发的人」，第三步拒绝「不该发的内容」，
 * 后两步拒绝「发得太多的行为」；额度判定放在行锁之后，使同一会话的并发发送串行化，
 * 三条额度不会被两个并发请求同时突破。</p>
 *
 * <p><b>只发文本</b>：本版 {@code POST /conversations/{id}/messages} 仅承载
 * {@link MessageType#TEXT}。申请卡与联系方式卡由 U6 的申请链路经
 * {@link ChatMessageWriter} 写入，与文本共用同一套取号、摘要与首条联系事件规则。</p>
 *
 * <p><b>日志纪律</b>：本类不打印任何消息正文或联系方式（编码规范安全红线）。</p>
 */
@Service
public class ChatMessageService {

    private final ChatService chatService;
    private final ConversationMapper conversationMapper;
    private final ConversationMemberMapper memberMapper;
    private final MessageMapper messageMapper;
    private final MediaService mediaService;
    private final SensitiveWordChecker sensitiveWordChecker;
    private final ChatMessageWriter messageWriter;
    private final ChatPushService chatPushService;
    private final RealtimePublisher realtimePublisher;
    private final ObjectMapper objectMapper;

    /**
     * 构造消息发送服务。
     *
     * @param chatService          会话主链服务（复用维护开关判定，保证两处口径一致）
     * @param conversationMapper   会话持久层（行锁取号）
     * @param memberMapper         会话成员持久层（成员校验）
     * @param messageMapper        消息持久层（未回复额度与图片日额度计数）
     * @param mediaService         媒体服务（图片归属 / commit 态校验）
     * @param sensitiveWordChecker 敏感词检测抽象（命中抛 {@code 40901}）
     * @param messageWriter        消息写入唯一落点（取号、摘要、首条联系事件）
     * @param chatPushService      新消息推送（未读期间只推首条，只推不落通知）
     * @param realtimePublisher    实时通道事件（事务提交后写 Redis 总线）
     * @param objectMapper         位置载荷规范化 JSON 序列化器
     */
    public ChatMessageService(ChatService chatService,
            ConversationMapper conversationMapper,
            ConversationMemberMapper memberMapper,
            MessageMapper messageMapper,
            MediaService mediaService,
            SensitiveWordChecker sensitiveWordChecker,
            ChatMessageWriter messageWriter,
            ChatPushService chatPushService,
            RealtimePublisher realtimePublisher,
            ObjectMapper objectMapper) {
        this.chatService = chatService;
        this.conversationMapper = conversationMapper;
        this.memberMapper = memberMapper;
        this.messageMapper = messageMapper;
        this.mediaService = mediaService;
        this.sensitiveWordChecker = sensitiveWordChecker;
        this.messageWriter = messageWriter;
        this.chatPushService = chatPushService;
        this.realtimePublisher = realtimePublisher;
        this.objectMapper = objectMapper;
    }

    /**
     * 统一发送入口（{@code POST /conversations/{id}/messages}）。
     *
     * <p>按载荷三选一路由：{@code content} → 文本、{@code media_id} → 图片、
     * {@code location} → 位置（U8 接入）。恰好一项非空；全空或同时传多项回
     * {@code 40001}，避免客户端误以为「两个都发了」。</p>
     *
     * @param userId         当前登录用户 ID（控制器已保证非 null）
     * @param conversationId 会话 ID
     * @param request        发送入参（三选一）
     * @return {@link MessageSendResponse}（消息 ID + 会话 ID + 序号 + 发送时刻）
     * @throws BizException {@code 40001} 载荷不是恰好一项；
     *         {@code 40305} 维护中 / 非成员 / 额度用尽；{@code 40901} 命中敏感词
     */
    @Transactional
    public MessageSendResponse sendMessage(Long userId, Long conversationId,
            MessageSendRequest request) {
        boolean hasContent = request.content() != null && !request.content().isBlank();
        boolean hasMedia = request.mediaId() != null && !request.mediaId().isBlank();
        boolean hasLocation = request.location() != null;
        int present = (hasContent ? 1 : 0) + (hasMedia ? 1 : 0) + (hasLocation ? 1 : 0);
        if (present != 1) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (hasContent) {
            return sendText(userId, conversationId, request);
        }
        if (hasMedia) {
            return sendImage(userId, conversationId, request.mediaId());
        }
        return sendLocation(userId, conversationId, request.location());
    }

    /**
     * 在会话内发送一条文本消息。
     *
     * <p>发送成功的副作用由 {@link ChatMessageWriter} 统一完成：消息行写入（{@code seq}
     * 由会话行锁内自增）、会话最后消息时间 / 类型 / 摘要更新、会话首条消息写一条渠道为
     * 「会话」的联系事件。接收方未读由「消息 seq &gt; 成员已读水位」自然推导，
     * 本方法不写未读计数。</p>
     *
     * @param userId         当前登录用户 ID（控制器已保证非 null）
     * @param conversationId 会话 ID
     * @param request        发送入参（正文）
     * @return {@link MessageSendResponse}（消息 ID + 会话 ID + 序号 + 发送时刻）
     * @throws BizException {@code 40305} 维护中 / 非成员 / 未回复额度用尽；
     *         {@code 40901} 命中敏感词
     */
    @Transactional
    public MessageSendResponse sendText(Long userId, Long conversationId,
            MessageSendRequest request) {
        chatService.requireMessageEnabled();
        requireMember(conversationId, userId);

        String content = request.content();
        if (content == null || content.isBlank()) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        sensitiveWordChecker.check(content);

        // 行锁之后再做额度判定：同一会话的并发发送在此排队，三条额度不会被同时突破
        ConversationEntity conversation = lockConversation(conversationId);
        requireUnrepliedQuota(conversationId, userId);

        MessageEntity message = messageWriter.appendLocked(conversation, userId,
                MessageType.TEXT, content, null, ChatMessageWriter.previewOf(content), null);
        return afterAppend(conversation, userId, message);
    }

    /**
     * 在会话内发送一条图片消息（R1 / R4 / R7 / R8）。
     *
     * <p>门禁次序固定：维护开关 → 成员 → 媒体归属 / commit 校验 → 会话行锁 →
     * 图片日额度 → 写入。媒体校验在行锁之前，避免为非本人媒体白占会话锁；
     * 日额度必须在行锁之后，使同一会话的并发发图串行计数。</p>
     *
     * @param userId         当前登录用户 ID
     * @param conversationId 会话 ID
     * @param mediaId        图片媒体 ID（须为本人已 commit 的图片）
     * @return {@link MessageSendResponse}（消息 ID + 会话 ID + 序号 + 发送时刻）
     * @throws BizException {@code 40001} 媒体非本人 / 未 commit / 非图片；
     *         {@code 40305} 维护中 / 非成员 / 图片日额度用尽
     */
    @Transactional
    public MessageSendResponse sendImage(Long userId, Long conversationId, String mediaId) {
        chatService.requireMessageEnabled();
        requireMember(conversationId, userId);
        mediaService.ensureOwnedCommittedImage(userId, mediaId);

        ConversationEntity conversation = lockConversation(conversationId);
        requireImageDailyQuota(conversationId, userId);

        MessageEntity message = messageWriter.appendLocked(conversation, userId,
                MessageType.IMAGE, null, Long.valueOf(mediaId), null, null);
        return afterAppend(conversation, userId, message);
    }

    /**
     * 在会话内发送一条位置消息（R2 / R10）。
     *
     * <p>门禁次序：维护开关 → 成员 → 字段校验 → 敏感词（名称 + 地址）→ 会话行锁 →
     * 写入。位置不计入未回复文本额度。落库前按 POI 三字段重新序列化，客户端多传的
     * 经纬度不会进入 {@code content}。</p>
     *
     * @param userId         当前登录用户 ID
     * @param conversationId 会话 ID
     * @param location       位置载荷（名称 / 地址 / 可空 POI ID）
     * @return {@link MessageSendResponse}（消息 ID + 会话 ID + 序号 + 发送时刻）
     * @throws BizException {@code 40001} 字段非法；{@code 40305} 维护中 / 非成员；
     *         {@code 40901} 名称或地址命中敏感词
     */
    @Transactional
    public MessageSendResponse sendLocation(Long userId, Long conversationId,
            LocationSendPayload location) {
        chatService.requireMessageEnabled();
        requireMember(conversationId, userId);
        validateLocation(location);
        sensitiveWordChecker.check(location.name());
        sensitiveWordChecker.check(location.address());

        ConversationEntity conversation = lockConversation(conversationId);
        MessageEntity message = messageWriter.appendLocked(conversation, userId,
                MessageType.LOCATION, toLocationJson(location), null, null, null);
        return afterAppend(conversation, userId, message);
    }

    /**
     * 校验位置载荷字段（服务层兜底；控制器侧另有 Bean Validation）。
     *
     * @param location 位置载荷
     * @throws BizException {@code 40001} 名称/地址为空或超长、POI ID 超长
     */
    private void validateLocation(LocationSendPayload location) {
        boolean invalid = location == null
                || location.name() == null || location.name().isBlank()
                || location.address() == null || location.address().isBlank()
                || location.name().length() > ChatLimits.LOCATION_NAME_MAX_LENGTH
                || location.address().length() > ChatLimits.LOCATION_ADDRESS_MAX_LENGTH
                || (location.poiId() != null
                        && location.poiId().length() > ChatLimits.LOCATION_POI_ID_MAX_LENGTH);
        if (invalid) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 把位置载荷序列化为规范化 JSON（只含名称 / 地址 / POI ID）。
     *
     * @param location 位置载荷
     * @return {@link String} 落库 JSON
     * @throws BizException {@code 40001} 序列化失败（正常不会发生）
     */
    private String toLocationJson(LocationSendPayload location) {
        try {
            return objectMapper.writeValueAsString(location);
        } catch (JsonProcessingException exception) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 消息落库后的统一副作用：恢复会话可见性、推送首条未读、发布实时事件。
     *
     * @param conversation 已加锁的会话
     * @param userId       发送者 user_id
     * @param message      已落库的消息
     * @return {@link MessageSendResponse} 发送结果
     */
    private MessageSendResponse afterAppend(ConversationEntity conversation, Long userId,
            MessageEntity message) {
        // V33：新消息唤醒被任一方删除的会话——清空双方成员行的 deleted_at，
        // 使会话重新出现在已删除方的列表并产生未读（删除是「仅自己、可恢复」的口径）。
        memberMapper.restoreVisibilityForMembers(conversation.getId());

        // 推送只在本会话未读期间推首条（KTD7），且只推不落站内通知（KTD6）；
        // 配额/通道不可用时静默降级，不影响已落库的消息。
        Long receiverId = userId.equals(conversation.getInitiatorId())
                ? conversation.getOwnerId()
                : conversation.getInitiatorId();
        chatPushService.notifyNewMessage(receiverId, conversation.getId());

        // 实时通道：事务内只登记事件，提交后才写 Redis 总线（回滚不会误推）。
        // 载荷只含会话 ID 与序号，正文由客户端按 seq 增量拉取。
        realtimePublisher.publishMessageNew(receiverId, conversation.getId(),
                message.getSeq(), userId);

        return new MessageSendResponse(message.getId(), conversation.getId(), message.getSeq(),
                message.getCreatedAt().toInstant(ZoneOffset.UTC));
    }

    /**
     * 断言当前用户是会话成员（R32：非成员与不存在同一响应，不泄露会话存在性）。
     *
     * @param conversationId 会话 ID
     * @param userId         当前用户 ID
     * @throws BizException {@code 40305}，文案为「会话不存在或已不可访问」
     */
    private void requireMember(Long conversationId, Long userId) {
        ConversationMemberEntity member = memberMapper.selectMember(conversationId, userId);
        if (member == null) {
            throw BizException.of(ErrorCode.NO_PERMISSION, ChatCopy.CONVERSATION_NOT_FOUND);
        }
    }

    /**
     * 加行锁读取会话；读不到视为已不可访问（与成员校验同一响应）。
     *
     * @param conversationId 会话 ID
     * @return {@link ConversationEntity} 加锁读到的会话
     * @throws BizException {@code 40305}，文案同成员校验
     */
    private ConversationEntity lockConversation(Long conversationId) {
        ConversationEntity conversation = conversationMapper.selectByIdForUpdate(conversationId);
        if (conversation == null) {
            throw BizException.of(ErrorCode.NO_PERMISSION, ChatCopy.CONVERSATION_NOT_FOUND);
        }
        return conversation;
    }

    /**
     * 断言未回复文本未达上限（R26）。
     *
     * @param conversationId 会话 ID
     * @param userId         当前发送者
     * @throws BizException {@code 40305}，文案为「等待对方回复后可继续发送」
     */
    private void requireUnrepliedQuota(Long conversationId, Long userId) {
        int unreplied = messageMapper.countUnrepliedText(conversationId, userId);
        if (unreplied >= ChatLimits.UNREPLIED_TEXT_LIMIT) {
            throw BizException.of(ErrorCode.NO_PERMISSION, ChatCopy.UNREPLIED_LIMIT);
        }
    }

    /**
     * 断言当日图片发送未达上限（R7 / KTD4）。
     *
     * <p>时间窗按 {@code Asia/Shanghai} 自然日计算，起含止不含；本方法必须在会话行锁
     * 之后调用，同一会话的并发发图才能串行计数。</p>
     *
     * @param conversationId 会话 ID
     * @param userId         当前发送者
     * @throws BizException {@code 40305}，文案为「今日图片发送已达上限」
     */
    private void requireImageDailyQuota(Long conversationId, Long userId) {
        ZoneId zone = RateLimitThresholds.ZONE;
        LocalDate today = LocalDate.now(zone);
        LocalDateTime startInclusive = today.atStartOfDay();
        LocalDateTime endExclusive = today.plusDays(1).atStartOfDay();
        int sent = messageMapper.countImageToday(conversationId, userId,
                startInclusive, endExclusive);
        if (sent >= ChatLimits.IMAGE_DAILY_LIMIT) {
            throw BizException.of(ErrorCode.NO_PERMISSION, ChatCopy.IMAGE_DAILY_LIMIT);
        }
    }
}
