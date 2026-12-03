/// 核心屏 golden 基线（I7 交付判据）。
///
/// 覆盖四态：我的（已登录 / 未登录）、详情（无图 / 长文）。
/// 全部使用合成数据，不含真实昵称、头像与用户照片（方案 §10 隐私约束）。
///
/// 基线更新命令（仅在确认改动符合设计稿后执行）：
///   flutter test test/golden/core_screens_golden_test.dart --update-goldens
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/core/network/api_client.dart';
import 'package:zhaoyazhao/domain/listing.dart';
import 'package:zhaoyazhao/domain/listing_category.dart';
import 'package:zhaoyazhao/domain/listing_detail.dart';
import 'package:zhaoyazhao/features/auth/auth_repository.dart';
import 'package:zhaoyazhao/features/detail/detail_screen.dart';
import 'package:zhaoyazhao/features/detail/post_detail_provider.dart';
import 'package:zhaoyazhao/features/profile/profile_dto.dart';
import 'package:zhaoyazhao/features/profile/profile_provider.dart';
import 'package:zhaoyazhao/features/profile/profile_screen.dart';

/// 固定会话 Notifier（不触登录流程与安全存储）。
class _StubSessionNotifier extends AuthSessionNotifier {
  /// 构造固定会话。
  ///
  /// 参数：[session] 初始会话（null＝未登录）。
  _StubSessionNotifier(this._session);

  /// 固定会话。
  final AuthSession? _session;

  @override
  AuthSession? build() => _session;
}

/// 固定本人资料 Notifier（golden 不需要网络）。
class _FixedProfileNotifier extends MyProfileNotifier {
  /// 构造固定资料。
  ///
  /// 参数：[value] 固定资料。
  _FixedProfileNotifier(this._value);

  /// 固定资料。
  final MyProfileDto _value;

  @override
  AsyncValue<MyProfileDto> build() => AsyncValue.data(_value);
}

/// 固定角标 Notifier（golden 不需要网络）。
class _FixedBadgesNotifier extends MyPageBadgesNotifier {
  /// 构造固定角标。
  ///
  /// 参数：[value] 固定角标。
  _FixedBadgesNotifier(this._value);

  /// 固定角标。
  final MyPageBadges _value;

  @override
  AsyncValue<MyPageBadges> build() => AsyncValue.data(_value);
}

/// 构造最小合法会话。
///
/// 参数：[userId] 用户 ID。
/// 返回：[AuthSession]。
AuthSession _session(String userId) => AuthSession(
  userId: userId,
  phone: '13800008000',
  token: 'jwt-golden-test',
  expireAt: DateTime(2099),
  isNewUser: false,
);

/// 合成本人资料（脱敏，不含真实头像）。
MyProfileDto _profile() => MyProfileDto.fromJson({
  'id': 1,
  'nickname': '王小明',
  'realname_status': 'passed',
  'phone_mask': '138****8000',
});

/// 构造一条详情域模型。
///
/// 参数：[description] 描述正文；[title] 标题。
/// 返回：[ListingDetail]。
ListingDetail _detail({
  required String description,
  String title = '九成新实木餐桌转让',
}) => ListingDetail(
  listing: Listing(
    id: 1001,
    title: title,
    category: ListingCategory.life,
    supplyDemand: SupplyDemand.supply,
    latitude: 30.2741,
    longitude: 120.1551,
    createdAt: DateTime(2026, 11, 1),
    price: 299,
    priceUnit: '元',
  ),
  description: description,
  publisher: const Publisher(id: '7', nickname: '王师傅', realNameVerified: true),
  completeness: CompletenessLevel.green,
  expireAt: null,
  contactChannel: ContactChannel.phone,
  contactMasked: '138****8000',
  leafCategoryId: 40101,
  templateFields: const [
    (label: '成色', value: '9 成新'),
    (label: '交易方式', value: '自提'),
  ],
  address: '文三路 100 号',
  mediaUrls: const [],
  favorited: false,
);

/// 泵入一个 390×844 的页面并等待稳定。
///
/// 参数：[tester] 测试句柄；[app] 已装配好的应用根（含 ProviderScope）。
/// 返回：[Future<void>]。
Future<void> _pumpGolden(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('golden：我的 · 已登录', (tester) async {
    await _pumpGolden(
      tester,
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            () => _StubSessionNotifier(_session('u-1')),
          ),
          myProfileProvider.overrideWith(
            () => _FixedProfileNotifier(_profile()),
          ),
          myPageBadgesProvider.overrideWith(
            () => _FixedBadgesNotifier(
              const MyPageBadges(activePosts: 3, favorites: 2, unread: 1),
            ),
          ),
        ],
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ProfileScreen(),
        ),
      ),
    );

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/profile_logged_in.png'),
    );
  });

  testWidgets('golden：我的 · 未登录', (tester) async {
    await _pumpGolden(
      tester,
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(() => _StubSessionNotifier(null)),
        ],
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ProfileScreen(),
        ),
      ),
    );

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/profile_logged_out.png'),
    );
  });

  testWidgets('golden：详情 · 无图', (tester) async {
    final detail = _detail(description: '九成新，无破损，可小刀。');
    await _pumpGolden(
      tester,
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            () => _StubSessionNotifier(_session('u-1')),
          ),
          // 详情页首帧后会读会话列表与上报浏览；用空 Dio 让这两条增益链路
          // 快速失败并被页面吞掉，避免依赖生产 networkHooks 装配。
          dioProvider.overrideWithValue(Dio()),
          postDetailProvider.overrideWith((ref, postId) async => detail),
        ],
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: DetailScreen(listingId: 1001),
        ),
      ),
    );

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/detail_no_image.png'),
    );
  });

  testWidgets('golden：详情 · 长文', (tester) async {
    final detail = _detail(
      title: '九成新实木餐桌转让，可小刀，自提优先',
      description:
          '桌子是去年买的，一直放在家里用，桌面没有明显划痕。'
          '尺寸是一米四乘八十，四个人吃饭刚好，六个人会略挤。'
          '因为搬家带不走，所以低价转给需要的朋友。'
          '自提地址在文三路 100 号，小区门口可以临时停车，'
          '工作日晚上七点后和周末全天都能看。'
          '价格已经标得很实在，诚心要的可以小刀，'
          '但请不要拿网上全新的价格来比，成色和用料都不一样。',
    );
    await _pumpGolden(
      tester,
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            () => _StubSessionNotifier(_session('u-1')),
          ),
          // 详情页首帧后会读会话列表与上报浏览；用空 Dio 让这两条增益链路
          // 快速失败并被页面吞掉，避免依赖生产 networkHooks 装配。
          dioProvider.overrideWithValue(Dio()),
          postDetailProvider.overrideWith((ref, postId) async => detail),
        ],
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: DetailScreen(listingId: 1001),
        ),
      ),
    );

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/detail_long_text.png'),
    );
  });
}
