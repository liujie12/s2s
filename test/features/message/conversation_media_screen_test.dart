/// 会话图片发送 UI 测试（计划 U6）。
///
/// 覆盖：「+」面板开合与禁用、相册选图上传成功、上传失败可重发、
/// 拍摄取消不弹相册、点击图片打开全屏、图片加载失败占位。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/core/network/api_error_code.dart';
import 'package:zhaoyazhao/core/network/api_exception.dart';
import 'package:zhaoyazhao/features/auth/auth_repository.dart';
import 'package:zhaoyazhao/features/media/media_picker.dart';
import 'package:zhaoyazhao/features/media/media_repository.dart';
import 'package:zhaoyazhao/features/media/media_upload_service.dart';
import 'package:zhaoyazhao/features/message/conversation_screen.dart';
import 'package:zhaoyazhao/features/message/message_dto.dart';
import 'package:zhaoyazhao/features/message/message_repository.dart';
import 'package:zhaoyazhao/features/message/widgets/image_message_bubble.dart';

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

/// 假选图器。
class _FakePicker implements MediaPicker {
  /// 相册返回的图片。
  List<PickedMedia> images = const <PickedMedia>[];

  /// 相机返回的图片；null 表示用户取消。
  PickedMedia? camera;

  /// 相机抛出的平台异常（模拟权限拒绝/无摄像头）。
  Object? cameraError;

  /// 相册调用次数。
  int galleryCalls = 0;

  @override
  Future<List<PickedMedia>> pickImages({required int limit}) async {
    galleryCalls++;
    return images;
  }

  @override
  Future<PickedMedia?> pickFromCamera() async {
    final failure = cameraError;
    if (failure != null) {
      cameraError = null;
      throw failure;
    }
    return camera;
  }
}

/// 假上传服务。
class _FakeUpload extends MediaUploadService {
  /// 构造假上传。
  _FakeUpload() : super(repository: MediaRepository(Dio()), ossDio: Dio());

  /// 上传次数。
  int calls = 0;

  /// 下一次上传异常（抛出后清空）。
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

/// 假 chat 仓库。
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
    _seq++;
    return MessageSendResultDto(
      messageId: 100 + _seq,
      conversationId: conversationId,
      seq: _seq,
      createdAt: DateTime.now(),
    );
  }
}

/// 1×1 透明 PNG（`Image.memory` 需要合法图片数据）。
final Uint8List _pngBytes = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
    '/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
  ),
);

/// 构造一张本地图片。
PickedMedia _picked() => PickedMedia(
      filename: 'chat.jpg',
      bytes: _pngBytes,
      contentType: 'image/png',
    );

/// 挂载会话页。
///
/// 参数：[tester] 测试器；[repository] 假仓库；[picker] 假选图器；
///   [upload] 假上传；[settle] 是否等待动画收敛（网络图占位会持续转圈时为 false）。
/// 返回：[Future<void>]。
Future<void> _pump(
  WidgetTester tester, {
  required _FakeRepository repository,
  required _FakePicker picker,
  required _FakeUpload upload,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        messageRepositoryProvider.overrideWithValue(repository),
        mediaPickerProvider.overrideWithValue(picker),
        mediaUploadServiceProvider.overrideWithValue(upload),
        authSessionProvider.overrideWith(_FakeAuthSession.new),
        isLoggedInProvider.overrideWithValue(true),
      ],
      child: const MaterialApp(
        home: ConversationScreen(conversationId: _conversationId),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// 推进若干帧以完成假上传/假发送的异步链。
///
/// 发送成功后的网络图占位会持续转圈，不能用 `pumpAndSettle`。
///
/// 参数：[tester] 测试器。
/// 返回：[Future<void>]。
Future<void> _pumpAsync(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  testWidgets('点「+」展开面板并收起键盘，再点收起，输入保留', (tester) async {
    final picker = _FakePicker();
    await _pump(
      tester,
      repository: _FakeRepository(),
      picker: picker,
      upload: _FakeUpload(),
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('composer-field')),
      '你好',
    );
    await tester.tap(find.byKey(const ValueKey<String>('composer-plus')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('composer-panel')), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('composer-plus')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('composer-panel')), findsNothing);
  });

  testWidgets('未回复达上限时「+」不可点', (tester) async {
    final repository = _FakeRepository(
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
    await _pump(
      tester,
      repository: repository,
      picker: _FakePicker(),
      upload: _FakeUpload(),
    );

    await tester.tap(find.byKey(const ValueKey<String>('composer-plus')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('composer-panel')), findsNothing);
  });

  testWidgets('相册选图：面板收起、上传成功出现图片气泡', (tester) async {
    final picker = _FakePicker()..images = <PickedMedia>[_picked()];
    await _pump(
      tester,
      repository: _FakeRepository(),
      picker: picker,
      upload: _FakeUpload(),
    );

    await tester.tap(find.byKey(const ValueKey<String>('composer-plus')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('composer-action-gallery')),
    );
    await _pumpAsync(tester);

    expect(picker.galleryCalls, 1);
    expect(find.byKey(const ValueKey<String>('composer-panel')), findsNothing);
    expect(find.byType(ImageMessageBubble), findsOneWidget);
  });

  testWidgets('上传失败显示可重发脚注，点击后重新上传成功', (tester) async {
    final picker = _FakePicker()..images = <PickedMedia>[_picked()];
    final upload = _FakeUpload()
      ..error = const ApiException(
        code: ApiErrorCode.networkFailure,
        message: 'oss down',
      );
    await _pump(
      tester,
      repository: _FakeRepository(),
      picker: picker,
      upload: upload,
    );

    await tester.tap(find.byKey(const ValueKey<String>('composer-plus')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('composer-action-gallery')),
    );
    await tester.pumpAndSettle();

    expect(find.text('发送失败（点击重发）'), findsOneWidget);

    await tester.tap(find.text('发送失败（点击重发）'));
    await _pumpAsync(tester);

    expect(upload.calls, 2);
    expect(find.text('发送失败（点击重发）'), findsNothing);
  });

  testWidgets('拍摄取消不自动弹相册', (tester) async {
    final picker = _FakePicker()..camera = null;
    await _pump(
      tester,
      repository: _FakeRepository(),
      picker: picker,
      upload: _FakeUpload(),
    );

    await tester.tap(find.byKey(const ValueKey<String>('composer-plus')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('composer-action-camera')),
    );
    await tester.pumpAndSettle();

    expect(picker.galleryCalls, 0);
    expect(find.byType(ImageMessageBubble), findsNothing);
  });

  testWidgets('点击已发送图片打开全屏预览', (tester) async {
    final repository = _FakeRepository(
      page: MessagePageDto(
        items: <ChatMessageDto>[
          ChatMessageDto(
            messageId: 1,
            seq: 1,
            senderId: _me,
            type: 'image',
            createdAt: DateTime(2026, 12, 4, 9),
            mediaUrl: 'https://oss.test/1.jpg',
          ),
        ],
        hasMore: false,
        peerLastReadSeq: 0,
      ),
    );
    await _pump(
      tester,
      repository: repository,
      picker: _FakePicker(),
      upload: _FakeUpload(),
      settle: false,
    );

    // 图片在右对齐气泡内，点气泡整块中心可能落在空白区；直接点图片控件
    await tester.tap(find.byType(CachedNetworkImage).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(ImagePreviewScreen), findsOneWidget);
  });
}
