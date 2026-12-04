package com.s2s.server.chat;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.s2s.server.chat.dto.MessageSendResponse;
import com.s2s.server.chat.entity.ConversationEntity;
import com.s2s.server.chat.entity.ConversationMemberEntity;
import com.s2s.server.chat.entity.MessageEntity;
import com.s2s.server.chat.mapper.ConversationMapper;
import com.s2s.server.chat.mapper.ConversationMemberMapper;
import com.s2s.server.chat.mapper.MessageMapper;
import com.s2s.server.common.constants.ChatLimits;
import com.s2s.server.common.error.BizException;
import com.s2s.server.common.error.ErrorCode;
import com.s2s.server.common.moderation.SensitiveWordChecker;
import com.s2s.server.contact.mapper.ContactEventMapper;
import com.s2s.server.post.MediaService;
import com.s2s.server.realtime.RealtimePublisher;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.LocalDateTime;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.mockito.InOrder;

/**
 * {@link ChatMessageService} 图片发送链路测试（计划 U2 / R4 / R7 / R8）。
 *
 * <p>覆盖：成功发图的消息形态（{@code type=image}、{@code media_id}、正文与摘要为空）、
 * 媒体归属 / commit 校验、图片日额度、门禁次序与「图片不计入未回复额度」。</p>
 */
class ChatImageMessageServiceTest {

    /** 当前登录用户（发起人）。 */
    private static final Long USER_ID = 11L;

    /** 会话另一方（帖子发布者）。 */
    private static final Long OTHER_ID = 22L;

    /** 会话 ID。 */
    private static final Long CONVERSATION_ID = 900L;

    /** 帖子 ID。 */
    private static final Long POST_ID = 3001L;

    /** 已 commit 的图片媒体 ID。 */
    private static final String MEDIA_ID = "555";

    private final ChatService chatService = mock(ChatService.class);
    private final ConversationMapper conversationMapper = mock(ConversationMapper.class);
    private final ConversationMemberMapper memberMapper = mock(ConversationMemberMapper.class);
    private final MessageMapper messageMapper = mock(MessageMapper.class);
    private final MediaService mediaService = mock(MediaService.class);
    private final ContactEventMapper contactEventMapper = mock(ContactEventMapper.class);
    private final SensitiveWordChecker sensitiveWordChecker = mock(SensitiveWordChecker.class);
    private final ChatMessageWriter messageWriter =
            new ChatMessageWriter(conversationMapper, messageMapper, contactEventMapper);
    private final ChatPushService chatPushService = mock(ChatPushService.class);
    private final RealtimePublisher realtimePublisher = mock(RealtimePublisher.class);

    private ChatMessageService messageService;

    /**
     * 每个用例前重建服务，默认：成员存在、行锁命中、当日图片数为 0。
     */
    @BeforeEach
    void setUp() {
        messageService = new ChatMessageService(chatService, conversationMapper, memberMapper,
                messageMapper, mediaService, sensitiveWordChecker, messageWriter, chatPushService,
                realtimePublisher, new ObjectMapper());
        when(memberMapper.selectMember(CONVERSATION_ID, USER_ID))
                .thenReturn(new ConversationMemberEntity());
        when(messageMapper.countImageToday(eq(CONVERSATION_ID), eq(USER_ID), any(), any()))
                .thenReturn(0);
    }

    /**
     * 成功发图：{@code type=image}、{@code media_id} 落库、正文与列表摘要为空。
     *
     * @return void；断言失败即图片被写成文本或摘要混入媒体 ID
     */
    @Test
    void sendsImageAndAdvancesSeq() {
        givenConversation(5);

        MessageSendResponse response = messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID);

        assertThat(response.seq()).isEqualTo(6);
        ArgumentCaptor<MessageEntity> messageCaptor = ArgumentCaptor.forClass(MessageEntity.class);
        verify(messageMapper).insert(messageCaptor.capture());
        MessageEntity message = messageCaptor.getValue();
        assertThat(message.getType()).isEqualTo(MessageType.IMAGE.dbValue());
        assertThat(message.getMediaId()).isEqualTo(555L);
        assertThat(message.getContent()).isNull();

        ArgumentCaptor<ConversationEntity> patchCaptor =
                ArgumentCaptor.forClass(ConversationEntity.class);
        verify(conversationMapper).updateById(patchCaptor.capture());
        assertThat(patchCaptor.getValue().getLastMessageType())
                .isEqualTo(MessageType.IMAGE.dbValue());
        assertThat(patchCaptor.getValue().getLastMessagePreview()).isNull();
    }

    /**
     * 引用非本人 / 未 commit / 非图片媒体：{@code 40001}，且不占用会话锁、不落消息。
     *
     * @return void；断言失败即用户可把他人媒体或未处理完的上传发进会话
     */
    @Test
    void rejectsNonOwnedMediaWithoutPersisting() {
        doThrow(BizException.of(ErrorCode.PARAM_INVALID))
                .when(mediaService).ensureOwnedCommittedImage(USER_ID, MEDIA_ID);

        assertThatThrownBy(() -> messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.PARAM_INVALID);
        verify(conversationMapper, never()).selectByIdForUpdate(any());
        verify(messageMapper, never()).insert(any(MessageEntity.class));
    }

    /**
     * 当日已发满 20 张：第 21 张回 {@code 40305} + 专用文案，不落消息。
     *
     * @return void；断言失败即日上限可被突破或复用了未回复额度文案
     */
    @Test
    void rejectsWhenImageDailyLimitReached() {
        givenConversation(9);
        when(messageMapper.countImageToday(eq(CONVERSATION_ID), eq(USER_ID), any(), any()))
                .thenReturn(ChatLimits.IMAGE_DAILY_LIMIT);

        assertThatThrownBy(() -> messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID))
                .isInstanceOf(BizException.class)
                .satisfies(thrown -> {
                    BizException exception = (BizException) thrown;
                    assertThat(exception.getErrorCode()).isEqualTo(ErrorCode.NO_PERMISSION);
                    assertThat(exception.getMessage()).isEqualTo(ChatCopy.IMAGE_DAILY_LIMIT);
                });
        verify(messageMapper, never()).insert(any(MessageEntity.class));
    }

    /**
     * 当日已发 19 张：第 20 张放行。
     *
     * @return void；断言失败即上限被提前一格拒绝（差一错误）
     */
    @Test
    void allowsTwentiethImage() {
        givenConversation(9);
        when(messageMapper.countImageToday(eq(CONVERSATION_ID), eq(USER_ID), any(), any()))
                .thenReturn(ChatLimits.IMAGE_DAILY_LIMIT - 1);

        MessageSendResponse response = messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID);

        assertThat(response.seq()).isEqualTo(10);
    }

    /**
     * 日额度计数必须在会话行锁之后：并发发图才会在同一把锁上串行。
     *
     * @return void；断言失败即两个并发请求可同时读到 19 而都放行
     */
    @Test
    void countsImageQuotaAfterConversationLock() {
        givenConversation(9);

        messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID);

        InOrder order = inOrder(conversationMapper, messageMapper);
        order.verify(conversationMapper).selectByIdForUpdate(CONVERSATION_ID);
        order.verify(messageMapper).countImageToday(eq(CONVERSATION_ID), eq(USER_ID),
                any(LocalDateTime.class), any(LocalDateTime.class));
    }

    /**
     * 图片不计入未回复文本额度：发图不查 {@code countUnrepliedText}。
     *
     * @return void；断言失败即连发三条文本后无法发图
     */
    @Test
    void doesNotApplyUnrepliedTextQuotaToImages() {
        givenConversation(3);

        messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID);

        verify(messageMapper, never()).countUnrepliedText(any(), any());
    }

    /**
     * 维护开关关闭：回 {@code 40305} 维护文案，且不碰成员 / 媒体 / 会话行。
     *
     * @return void；断言失败即维护态下仍能发图
     */
    @Test
    void rejectsWhenMessageSwitchOff() {
        doThrow(BizException.of(ErrorCode.NO_PERMISSION, ChatCopy.MAINTENANCE))
                .when(chatService).requireMessageEnabled();

        assertThatThrownBy(() -> messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID))
                .isInstanceOf(BizException.class)
                .satisfies(thrown -> assertThat(((BizException) thrown).getMessage())
                        .isEqualTo(ChatCopy.MAINTENANCE));
        verify(memberMapper, never()).selectMember(any(), any());
        verify(mediaService, never()).ensureOwnedCommittedImage(any(), any());
    }

    /**
     * 非成员发图：与「会话不存在」同一响应，且不校验媒体。
     *
     * @return void；断言失败即第三方可探测会话存在性或向其写入图片
     */
    @Test
    void rejectsNonMember() {
        when(memberMapper.selectMember(CONVERSATION_ID, USER_ID)).thenReturn(null);

        assertThatThrownBy(() -> messageService.sendImage(USER_ID, CONVERSATION_ID, MEDIA_ID))
                .isInstanceOf(BizException.class)
                .satisfies(thrown -> {
                    BizException exception = (BizException) thrown;
                    assertThat(exception.getErrorCode()).isEqualTo(ErrorCode.NO_PERMISSION);
                    assertThat(exception.getMessage()).isEqualTo(ChatCopy.CONVERSATION_NOT_FOUND);
                });
        verify(mediaService, never()).ensureOwnedCommittedImage(any(), any());
    }

    /**
     * 准备一例会话说：按给定 {@code last_seq} 返回行锁结果，并让消息插入回填 ID。
     *
     * @param lastSeq 会话当前序号水位
     */
    private void givenConversation(int lastSeq) {
        when(conversationMapper.selectByIdForUpdate(CONVERSATION_ID))
                .thenReturn(conversation(lastSeq));
        doAnswer(invocation -> {
            MessageEntity inserted = invocation.getArgument(0);
            inserted.setId(100L);
            return 1;
        }).when(messageMapper).insert(any(MessageEntity.class));
    }

    /**
     * 构造会话实体（含帖子与双方 ID）。
     *
     * @param lastSeq 会话当前序号水位
     * @return {@link ConversationEntity} 未加锁的测试数据
     */
    private ConversationEntity conversation(int lastSeq) {
        ConversationEntity conversation = new ConversationEntity();
        conversation.setId(CONVERSATION_ID);
        conversation.setPostId(POST_ID);
        conversation.setInitiatorId(USER_ID);
        conversation.setOwnerId(OTHER_ID);
        conversation.setLastSeq(lastSeq);
        return conversation;
    }
}
