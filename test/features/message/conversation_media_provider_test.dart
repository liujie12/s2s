/// 会话图片/位置数据层测试（计划 U5）。
///
/// 覆盖：图片上传→发送、上传失败重传、发送失败复用同一 media_id 与幂等键、
/// 图片日额度 40305 只提示、位置载荷三字段、图片不计入未回复文本额度。
/// 经 `messageRepositoryProvider` 与 `mediaUploadServiceProvider` 注入假实现，
/// 不走网络。
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/core/network/api_error_code.dart';
import 'package:zhaoyazhao/core/network/api_exception.dart';
import 'package:zhaoyazhao/features/auth/auth_repository.dart';
import 'package:zhaoyazhao/features/media/media_picker.dart';
import 'package:zhaoyazhao/features/media/media_repository.dart';
import 'package:zhaoyazhao/features/media/media_upload_service.dart';
import 'package:zhaoyazhao/features/message/conversation_provider.dart';
import 'package:zhaoyazhao/features/message/message_dto.dart';
import 'package:zhaoyazhao/features/message/message_repository.dart';

/// 当前用户 ID。
const int _me = 3;

/// 会话 ID。
const int _conversationId = 7;

/// 固定登录态。
class _FakeAuthSession extends AuthSessionNotifier {
  @override
  AuthSession? build() => AuthSession(
        userId: '$_me',
        phone: '13800000000',
        token: 'token',
        expireAt: DateTime.now().add(const Duration(days: 1)),
        isNewUser: false,
      );
}

/// 假媒体上传服务（只覆盖 upload）。
class _FakeUpload extends MediaUploadService {
  /// 构造假上传（依赖仅为满足 super，不会被使用）。
  _FakeUpload() : super(repository: MediaRepository(Dio()), ossDio: Dio());

  /// 上传调用次数。
  int calls = 0;

  /// 下一次上传抛出的异常（抛出后清空，便于重试成功）。
  Object? error;

  @override
  Future<UploadedMedia> upload(PickedMedia media) async {
    calls++;
    final failure = error;
    if (failure != null) {
      error = null;
      throw failure;
    }
    return const UploadedMedia(
      mediaId: 'm-1',
      url: 'https://oss.test/m-1',
      auditStatus: 'pass',
    );
  }
}

/// 假 chat 仓库（只实现会话详情所需方法）。
class _FakeRepository extends MessageRepository {
  /// 构造假仓库。
  _FakeRepository({MessagePageDto? page})
      : _page = page ??
            const MessagePageDto(
              items: <ChatMessageDto>[],
              hasMore: false,
              peerLastReadSeq: 0,
            ),
        super(Dio());

  final MessagePageDto _page;

  /// 发送请求体（三字段）。
  final List<Map<String, Object?>> sendBodies = <Map<String, Object?>>[];

  /// 每次发送收到的幂等键。
  final List<String?> idemKeys = <String?>[];

  /// 下一次发送抛出的异常（抛出后清空，便于重试成功）。
  Object? sendError;

  int _seq = 0;

  @override
  Future<MessagePageDto> fetchMessages({
    required int conversationId,
    int? beforeSeq,
    int? afterSeq,
    int pageSize = 30,
    String? interactionId,
  }) async {
    return _page;
  }

  @override
  Future<ContactApplyStateDto> fetchApplyState({
    required int conversationId,
    String? interactionId,
  }) async {
    throw const ApiException(
      code: ApiErrorCode.networkFailure,
      message: 'no apply in fake',
    );
  }

  @override
  Future<ConversationReadResultDto> markRead({
    required int conversationId,
    String? interactionId,
    String? idempotencyKey,
  }) async {
    return const ConversationReadResultDto(lastReadSeq: 0);
  }

  @override
  Future<ConversationPageDto> fetchConversations({
    int page = 1,
    int pageSize = 20,
    String? interactionId,
  }) async {
    return const ConversationPageDto(
      items: <ConversationDto>[],
      total: 0,
      page: 1,
      pageSize: 20,
    );
  }

  @override
  Future<UnreadSummaryDto> fetchUnreadSummary({String? interactionId}) async {
    return UnreadSummaryDto.zero;
  }

  @override
  Future<MessageSendResultDto> sendMessage({
    required int conversationId,
    String? content,
    String? mediaId,
    LocationPayload? location,
    String? interactionId,
    String? idempotencyKey,
  }) async {
    sendBodies.add(<String, Object?>{
      'content': content,
      'media_id': mediaId,
      'location': location?.toJson(),
    });
    idemKeys.add(idempotencyKey);
    final failure = sendError;
    if (failure != null) {
      sendError = null;
      throw failure;
    }
    _seq++;
    return MessageSendResultDto(
      messageId: 100 + _seq,
      conversationId: conversationId,
      seq: _seq,
      createdAt: DateTime.now(),
    );
  }
}

/// 构造一张本地图片。
PickedMedia _picked() => PickedMedia(
      filename: 'chat.jpg',
      bytes: Uint8List.fromList(<int>[1, 2, 3]),
      contentType: 'image/jpeg',
    );

/// 启动会话状态机并保持监听（autoDispose 不被释放）。
///
/// 参数：[container] 测试容器。
/// 返回：[ConversationNotifier]。
Future<ConversationNotifier> _ready(ProviderContainer container) async {
  container.listen(conversationProvider(_conversationId), (_, _) {});
  await container.read(conversationProvider(_conversationId).future);
  return container.read(conversationProvider(_conversationId).notifier);
}

/// 读取当前快照。
///
/// 参数：[container] 测试容器。
/// 返回：[ConversationData]。
ConversationData _data(ProviderContainer container) =>
    container.read(conversationProvider(_conversationId)).asData!.value;

void main() {
  late _FakeRepository repository;
  late _FakeUpload upload;
  late ProviderContainer container;

  setUp(() {
    repository = _FakeRepository();
    upload = _FakeUpload();
    container = ProviderContainer(
      overrides: [
        messageRepositoryProvider.overrideWithValue(repository),
        mediaUploadServiceProvider.overrideWithValue(upload),
        authSessionProvider.overrideWith(_FakeAuthSession.new),
      ],
    );
    addTearDown(container.dispose);
  });

  test('发图：先上传再只带 media_id 发送，成功后替换本地行', () async {
    final notifier = await _ready(container);

    final feedback = await notifier.sendImage(_picked());

    expect(feedback.keepDraft, isFalse);
    expect(upload.calls, 1);
    expect(repository.sendBodies.single['media_id'], 'm-1');
    expect(repository.sendBodies.single['content'], isNull);
    final data = _data(container);
    expect(data.pending, isEmpty);
    expect(data.messages.where((m) => m.type == 'image'), hasLength(1));
    expect(data.messages.single.mediaUrl, 'https://oss.test/m-1',
        reason: '发送成功后本地应带上传返回的 URL，立即显示图片而不是失败占位');
  });

  test('上传失败：本地行置 failed 且无 media_id；重试重新上传', () async {
    upload.error = const ApiException(
      code: ApiErrorCode.networkFailure,
      message: 'oss down',
    );
    final notifier = await _ready(container);

    await notifier.sendImage(_picked());

    var data = _data(container);
    expect(data.pending.single.status, PendingMessageStatus.failed);
    expect(data.pending.single.mediaId, isNull);
    expect(repository.sendBodies, isEmpty);

    await notifier.retry(data.pending.single.localId);

    expect(upload.calls, 2);
    expect(repository.sendBodies.single['media_id'], 'm-1');
    expect(_data(container).pending, isEmpty);
  });

  test('发送失败：重试复用同一 media_id 与同一幂等键', () async {
    repository.sendError = const ApiException(
      code: ApiErrorCode.networkFailure,
      message: 'net down',
    );
    final notifier = await _ready(container);

    await notifier.sendImage(_picked());

    var data = _data(container);
    expect(data.pending.single.status, PendingMessageStatus.failed);
    expect(data.pending.single.mediaId, 'm-1');
    final firstKey = repository.idemKeys.single;

    await notifier.retry(data.pending.single.localId);

    expect(upload.calls, 1, reason: '发送失败不应重新上传');
    expect(repository.idemKeys, hasLength(2));
    expect(repository.idemKeys[1], firstKey);
    expect(repository.sendBodies.last['media_id'], 'm-1');
  });

  test('图片日额度 40305：移除本地行并提示，不置维护只读', () async {
    repository.sendError = const ApiException(
      code: ApiErrorCode.noPermission,
      message: '今日图片发送已达上限',
    );
    final notifier = await _ready(container);

    final feedback = await notifier.sendImage(_picked());

    expect(feedback.error?.message, '今日图片发送已达上限');
    final data = _data(container);
    expect(data.pending, isEmpty);
    expect(data.maintenance, isFalse);
    expect(data.isComposerDisabled, isFalse);
  });

  test('发位置：只带 location 三字段，成功后生成位置消息', () async {
    final notifier = await _ready(container);

    await notifier.sendLocation(
      const LocationPayload(name: '西门', address: '某路 1 号', poiId: 'B123'),
    );

    expect(repository.sendBodies.single['location'], {
      'name': '西门',
      'address': '某路 1 号',
      'poi_id': 'B123',
    });
    expect(repository.sendBodies.single['content'], isNull);
    expect(_data(container).messages.single.type, 'location');
  });

  test('图片不计入未回复文本额度', () async {
    repository = _FakeRepository(
      page: MessagePageDto(
        items: <ChatMessageDto>[
          for (var i = 1; i <= 3; i++)
            ChatMessageDto(
              messageId: i,
              seq: i,
              senderId: _me,
              type: 'text',
              createdAt: DateTime(2026, 12, 4, 9, i),
              content: '第$i条',
            ),
        ],
        hasMore: false,
        peerLastReadSeq: 0,
      ),
    );
    container.dispose();
    container = ProviderContainer(
      overrides: [
        messageRepositoryProvider.overrideWithValue(repository),
        mediaUploadServiceProvider.overrideWithValue(upload),
        authSessionProvider.overrideWith(_FakeAuthSession.new),
      ],
    );
    addTearDown(container.dispose);
    final notifier = await _ready(container);

    await notifier.sendImage(_picked());

    final data = _data(container);
    expect(data.unrepliedTextCount, 3, reason: '图片不应增加未回复文本计数');
    expect(data.messages.where((m) => m.type == 'image'), hasLength(1));
  });
}
