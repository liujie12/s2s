package com.s2s.server.chat;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.s2s.server.chat.dto.LocationSendPayload;
import com.s2s.server.chat.dto.MessageSendRequest;
import com.s2s.server.chat.dto.MessageSendResponse;
import com.s2s.server.chat.entity.ConversationEntity;
import com.s2s.server.chat.entity.ConversationMemberEntity;
import com.s2s.server.chat.entity.MessageEntity;
import com.s2s.server.chat.mapper.ConversationMapper;
import com.s2s.server.chat.mapper.ConversationMemberMapper;
import com.s2s.server.chat.mapper.MessageMapper;
import com.s2s.server.common.error.BizException;
import com.s2s.server.common.error.ErrorCode;
import com.s2s.server.common.moderation.SensitiveWordChecker;
import com.s2s.server.contact.mapper.ContactEventMapper;
import com.s2s.server.post.MediaService;
import com.s2s.server.realtime.RealtimePublisher;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

/**
 * {@link ChatMessageService} 位置发送链路测试（计划 U8 / R2 / R10）。
 *
 * <p>覆盖：合法位置落库为规范化 POI JSON、字段校验、敏感词、非成员/维护态、
 * 以及「请求携带经纬度也会被丢弃」。</p>
 */
class ChatLocationMessageServiceTest {

    /** 当前登录用户。 */
    private static final Long USER_ID = 11L;

    /** 会话另一方。 */
    private static final Long OTHER_ID = 22L;

    /** 会话 ID。 */
    private static final Long CONVERSATION_ID = 900L;

    /** 帖子 ID。 */
    private static final Long POST_ID = 3001L;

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
    private final ObjectMapper objectMapper = new ObjectMapper();

    private ChatMessageService messageService;

    /**
     * 每个用例前重建服务，默认成员存在、行锁命中。
     */
    @BeforeEach
    void setUp() {
        messageService = new ChatMessageService(chatService, conversationMapper, memberMapper,
                messageMapper, mediaService, sensitiveWordChecker, messageWriter, chatPushService,
                realtimePublisher, objectMapper);
        when(memberMapper.selectMember(CONVERSATION_ID, USER_ID))
                .thenReturn(new ConversationMemberEntity());
    }

    /**
     * 合法位置：{@code type=location}，正文为规范化 POI JSON，摘要为空。
     *
     * @return void；断言失败即位置被写成普通文本或摘要混入 JSON
     */
    @Test
    void sendsLocationAsNormalizedJson() {
        givenConversation(5);

        MessageSendResponse response = messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("西门", "某路 1 号", "B123"));

        assertThat(response.seq()).isEqualTo(6);
        ArgumentCaptor<MessageEntity> messageCaptor = ArgumentCaptor.forClass(MessageEntity.class);
        verify(messageMapper).insert(messageCaptor.capture());
        MessageEntity message = messageCaptor.getValue();
        assertThat(message.getType()).isEqualTo(MessageType.LOCATION.dbValue());
        assertThat(message.getContent())
                .contains("\"name\":\"西门\"")
                .contains("\"address\":\"某路 1 号\"")
                .contains("\"poi_id\":\"B123\"")
                .doesNotContain("lat")
                .doesNotContain("lng");
        assertThat(message.getMediaId()).isNull();

        ArgumentCaptor<ConversationEntity> patchCaptor =
                ArgumentCaptor.forClass(ConversationEntity.class);
        verify(conversationMapper).updateById(patchCaptor.capture());
        assertThat(patchCaptor.getValue().getLastMessageType())
                .isEqualTo(MessageType.LOCATION.dbValue());
        assertThat(patchCaptor.getValue().getLastMessagePreview()).isNull();
    }

    /**
     * 名称或地址为空/超长、POI ID 超长：{@code 40001}，不落消息。
     *
     * @return void；断言失败即非法位置可被写入
     */
    @Test
    void rejectsInvalidLocationFields() {
        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("", "地址", null)))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.PARAM_INVALID);
        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("名称", " ", null)))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.PARAM_INVALID);
        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("名".repeat(61), "地址", null)))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.PARAM_INVALID);
        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("名称", "地".repeat(121), null)))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.PARAM_INVALID);
        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("名称", "地址", "P".repeat(33))))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.PARAM_INVALID);
        verify(messageMapper, never()).insert(any(MessageEntity.class));
    }

    /**
     * 名称命中敏感词：{@code 40901}，不落消息。
     *
     * @return void；断言失败即被拦位置已进库
     */
    @Test
    void rejectsSensitiveLocationName() {
        doThrow(BizException.of(ErrorCode.SENSITIVE_WORD))
                .when(sensitiveWordChecker).check("违禁地点");

        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("违禁地点", "地址", null)))
                .isInstanceOf(BizException.class)
                .extracting(thrown -> ((BizException) thrown).getErrorCode())
                .isEqualTo(ErrorCode.SENSITIVE_WORD);
        verify(messageMapper, never()).insert(any(MessageEntity.class));
    }

    /**
     * 非成员发位置：与「会话不存在」同一响应，且不写消息。
     *
     * @return void；断言失败即第三方可向他人会话写入位置
     */
    @Test
    void rejectsNonMember() {
        when(memberMapper.selectMember(CONVERSATION_ID, USER_ID)).thenReturn(null);

        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("西门", "某路 1 号", null)))
                .isInstanceOf(BizException.class)
                .satisfies(thrown -> {
                    BizException exception = (BizException) thrown;
                    assertThat(exception.getErrorCode()).isEqualTo(ErrorCode.NO_PERMISSION);
                    assertThat(exception.getMessage()).isEqualTo(ChatCopy.CONVERSATION_NOT_FOUND);
                });
        verify(messageMapper, never()).insert(any(MessageEntity.class));
    }

    /**
     * 维护开关关闭：{@code 40305} 维护文案，且不碰成员与行锁。
     *
     * @return void；断言失败即维护态下仍能发位置
     */
    @Test
    void rejectsWhenMessageSwitchOff() {
        doThrow(BizException.of(ErrorCode.NO_PERMISSION, ChatCopy.MAINTENANCE))
                .when(chatService).requireMessageEnabled();

        assertThatThrownBy(() -> messageService.sendLocation(USER_ID, CONVERSATION_ID,
                new LocationSendPayload("西门", "某路 1 号", null)))
                .isInstanceOf(BizException.class)
                .satisfies(thrown -> assertThat(((BizException) thrown).getMessage())
                        .isEqualTo(ChatCopy.MAINTENANCE));
        verify(memberMapper, never()).selectMember(any(), any());
    }

    /**
     * 请求体多传经纬度：反序列化时丢弃，DTO 只保留 POI 三字段。
     *
     * @throws Exception JSON 解析失败时抛出
     */
    @Test
    void dropsUnknownCoordinatesOnDeserialization() throws Exception {
        ObjectMapper lenient = new ObjectMapper()
                .configure(DeserializationFeature.FAIL_ON_UNKNOWN_PROPERTIES, false);

        MessageSendRequest request = lenient.readValue(
                "{\"location\":{\"name\":\"西门\",\"address\":\"某路 1 号\","
                        + "\"poi_id\":\"B123\",\"lat\":31.2,\"lng\":121.4}}",
                MessageSendRequest.class);

        assertThat(request.location())
                .isEqualTo(new LocationSendPayload("西门", "某路 1 号", "B123"));
    }

    /**
     * 统一入口把仅含 location 的载荷路由到位置分支。
     */
    @Test
    void sendMessageRoutesLocationPayload() {
        givenConversation(1);

        MessageSendResponse response = messageService.sendMessage(USER_ID, CONVERSATION_ID,
                new MessageSendRequest(null, null,
                        new LocationSendPayload("西门", "某路 1 号", null)));

        assertThat(response.seq()).isEqualTo(2);
        verify(messageMapper).insert(any(MessageEntity.class));
    }

    /**
     * 准备会话：按给定 {@code last_seq} 返回行锁结果，并让消息插入回填 ID。
     *
     * @param lastSeq 会话当前序号水位
     */
    private void givenConversation(int lastSeq) {
        ConversationEntity conversation = new ConversationEntity();
        conversation.setId(CONVERSATION_ID);
        conversation.setPostId(POST_ID);
        conversation.setInitiatorId(USER_ID);
        conversation.setOwnerId(OTHER_ID);
        conversation.setLastSeq(lastSeq);
        when(conversationMapper.selectByIdForUpdate(CONVERSATION_ID)).thenReturn(conversation);
        doAnswer(invocation -> {
            MessageEntity inserted = invocation.getArgument(0);
            inserted.setId(100L);
            return 1;
        }).when(messageMapper).insert(any(MessageEntity.class));
    }
}
