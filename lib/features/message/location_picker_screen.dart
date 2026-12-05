/// 位置选择弹层（计划 U9；R2 / R10）。
///
/// 与发现页「选择位置」保持同一套交互骨架（2026-12-05 用户裁定）：
/// 搜索地点 + 地图选点 + 当前定位（可重新定位）；不含半径与最近使用。
/// 选中后返回 POI 级载荷（名称 / 地址 / 可空 POI ID），不把坐标带出本层。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/text/location_label.dart';
import '../../design_tokens.dart';
import '../../router/app_router.dart';
import '../../widgets/app_sheet.dart';
import '../location/amap_degrade.dart';
import '../location/high_accuracy_locator.dart';
import '../location/location_center.dart';
import '../location/location_permission.dart';
import '../location/poi_search.dart';
import '../location/reverse_geocode.dart';
import '../location/route_services.dart';
import '../publish/map_selector_screen.dart';
import 'message_dto.dart';

/// 逆地理能力入口（测试可覆写）。
typedef ReverseGeocodeFn = Future<String> Function({
  required double lat,
  required double lng,
  void Function(AmapDegradeReason reason)? onDegraded,
});

/// 默认逆地理实现。
final reverseGeocodeFnProvider = Provider<ReverseGeocodeFn>(
  (ref) => ({required lat, required lng, onDegraded}) =>
      reverseGeocodeLabel(lat: lat, lng: lng, onDegraded: onDegraded),
);

/// 弹层最大高度（与发现页筛选面板同口径）。
const double _kSheetMaxHeight = 500;

/// 打开位置选择弹层。
///
/// 参数：[context] 上下文。
/// 返回：选中的位置载荷；用户取消时为 null。
Future<LocationPayload?> showLocationPickerSheet(BuildContext context) {
  return showAppSheet<LocationPayload>(
    context: context,
    // 与发现页一致：不压暗背后内容，用户仍能看见会话。
    barrierColor: Colors.transparent,
    builder: (sheetContext) => Padding(
      // 搜索框弹键盘时整层抬起，避免输入区被键盘盖住。
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: const SafeArea(top: false, child: LocationPickerSheet()),
    ),
  );
}

/// 位置选择弹层内容。
class LocationPickerSheet extends ConsumerStatefulWidget {
  /// 构造位置选择弹层内容。
  const LocationPickerSheet({super.key});

  @override
  ConsumerState<LocationPickerSheet> createState() =>
      _LocationPickerSheetState();
}

/// 位置选择弹层状态。
class _LocationPickerSheetState extends ConsumerState<LocationPickerSheet> {
  /// 搜索关键词输入控制器。
  final TextEditingController _keyword = TextEditingController();

  /// POI 搜索结果。
  List<PoiSuggestion> _results = const <PoiSuggestion>[];

  /// 是否正在搜索。
  bool _searching = false;

  /// 是否正在定位。
  bool _locating = false;

  /// 当前定位的地址文案（空串表示尚未取得）。
  String _address = '';

  /// 发送链路的错误提示（显示在发送按钮上方）。
  String? _error;

  /// 「重新定位」的失败提示（显示在当前定位行下方）。
  String? _relocateError;

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  /// 按关键词搜索 POI。
  ///
  /// 参数：[raw] 输入关键词。
  /// 返回：[Future<void>]。
  Future<void> _search(String raw) async {
    final keyword = raw.trim();
    if (keyword.isEmpty || _searching) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _error = null;
    });
    final results = await ref.read(poiSearchFnProvider)(keywords: keyword);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _results = results;
    });
  }

  /// 定位 + 逆地理。
  ///
  /// 参数：[send] 为 true 时成功即返回载荷（发送当前位置）；否则只刷新
  ///   「当前定位」行文案（重新定位）。
  /// 返回：[Future<void>]。
  Future<void> _resolveCurrent({required bool send}) async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _error = null;
      _relocateError = null;
    });

    if (ref.read(locationPermissionProvider) !=
        LocationPermissionPhase.granted) {
      await ref.read(locationPermissionProvider.notifier).requestPermission();
    }
    if (ref.read(locationPermissionProvider) !=
        LocationPermissionPhase.granted) {
      if (!mounted) return;
      _fail(
        send: send,
        sendMessage: '未获得定位权限，请在系统设置中允许后重试',
        relocateMessage: '未获得定位权限，请在系统设置中允许后重试',
      );
      return;
    }

    final fix = await ref.read(highAccuracyLocatorProvider).locate();
    if (!mounted) return;
    if (fix == null) {
      _fail(
        send: send,
        sendMessage: '暂时无法获取当前位置，请搜索地点',
        relocateMessage: '重新定位失败，请检查定位权限后重试',
      );
      return;
    }

    final label = await ref.read(reverseGeocodeFnProvider)(
      lat: fix.lat,
      lng: fix.lng,
    );
    if (!mounted) return;
    if (label.isEmpty) {
      _fail(
        send: send,
        sendMessage: '暂时无法获取位置名称，请搜索地点',
        relocateMessage: '暂时无法获取位置名称，请搜索地点',
      );
      return;
    }

    setState(() {
      _locating = false;
      _address = label;
    });
    if (send) {
      _finish(LocationPayload(name: '我的位置', address: label));
    }
  }

  /// 收尾一次失败的定位/逆地理，按入口写到对应提示位。
  ///
  /// 参数：[send] 是否来自「发送当前位置」；[sendMessage] / [relocateMessage]
  ///   两种入口各自的提示文案。
  /// 返回：void。
  void _fail({
    required bool send,
    required String sendMessage,
    required String relocateMessage,
  }) {
    setState(() {
      _locating = false;
      if (send) {
        _error = sendMessage;
      } else {
        _relocateError = relocateMessage;
      }
    });
  }

  /// 地图选点：选点页确认后直接发送该位置。
  ///
  /// 参数：无。
  /// 返回：[Future<void>]。
  Future<void> _pickOnMap() async {
    final fix = ref.read(locationFixProvider);
    final MapPickResult? result = await context.push<MapPickResult>(
      AppRoutes.mapSelector,
      extra: MapSelectorArgs(
        lat: fix?.lat,
        lng: fix?.lng,
        purpose: MapSelectorPurpose.chat,
      ),
    );
    if (result == null || !mounted) return;
    // 气泡主标题用短地名，副标题保留完整地址；逆地理不可用时退「自选位置」。
    final String name = shortLocationLabel(result.address);
    _finish(
      LocationPayload(
        name: name.isEmpty ? '自选位置' : name,
        address: result.address,
      ),
    );
  }

  /// 返回选中的位置载荷。
  ///
  /// 参数：[payload] 位置载荷。
  /// 返回：void。
  void _finish(LocationPayload payload) {
    Navigator.of(context).pop(payload);
  }

  @override
  Widget build(BuildContext context) {
    final double height = math.min(
      _kSheetMaxHeight,
      MediaQuery.sizeOf(context).height * 0.72,
    );
    return SizedBox(
      height: height,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(AppColors.surface),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const _SheetHandle(),
            _buildHeader(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: _buildSearchField()),
                        const SizedBox(width: AppSpacing.sm),
                        _MapPickButton(onTap: _pickOnMap),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _buildCurrentLocationBlock(),
                    if (_searching || _results.isNotEmpty || _error != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _buildSearchFeedback(),
                    ],
                  ],
                ),
              ),
            ),
            _buildSendCurrentButton(),
          ],
        ),
      ),
    );
  }

  /// 标题行：标题 + 关闭。
  ///
  /// 参数：无。
  /// 返回：标题行控件。
  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          Text(
            '选择位置',
            style: TextStyle(
              fontSize: AppTypeScale.h3.size,
              fontWeight: FontWeight.w600,
              color: const Color(AppColors.textPrimary),
            ),
          ),
          const Spacer(),
          GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            behavior: HitTestBehavior.opaque,
            child: const Padding(
              padding: EdgeInsets.all(AppSpacing.sm),
              child: Icon(
                Icons.close,
                size: 18,
                color: Color(AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 搜索输入框（与发现页同款：圆角搜索框 + 前缀图标）。
  ///
  /// 参数：无。
  /// 返回：搜索框控件。
  Widget _buildSearchField() {
    return SizedBox(
      height: 40,
      child: TextField(
        key: const ValueKey<String>('location-search-field'),
        controller: _keyword,
        textInputAction: TextInputAction.search,
        onSubmitted: _search,
        onChanged: (_) => setState(() {}),
        style: TextStyle(
          fontSize: AppTypeScale.body.size,
          color: const Color(AppColors.textPrimary),
        ),
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜索小区、商圈、地标',
          hintStyle: TextStyle(
            fontSize: AppTypeScale.body.size,
            color: const Color(AppColors.textPlaceholder),
          ),
          prefixIcon: const Icon(
            Icons.search,
            size: 18,
            color: Color(AppColors.textSecondary),
          ),
          filled: true,
          fillColor: const Color(AppColors.background),
          contentPadding: EdgeInsets.zero,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: const BorderSide(color: Color(AppColors.border)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: const BorderSide(color: Color(AppColors.border)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: const BorderSide(color: Color(AppColors.primary)),
          ),
        ),
      ),
    );
  }

  /// 当前定位块：标签 + 地址 + 「重新定位」。
  ///
  /// 参数：无。
  /// 返回：当前定位块控件。
  Widget _buildCurrentLocationBlock() {
    final String label;
    if (_locating) {
      label = '定位中…';
    } else if (_address.isEmpty) {
      label = '尚未获取当前位置';
    } else {
      label = _address;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '当前定位',
          style: TextStyle(
            fontSize: AppTypeScale.small.size,
            color: const Color(AppColors.textSecondary),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Icon(
              Icons.location_on_outlined,
              size: 18,
              color: Color(AppColors.primary),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  fontWeight: FontWeight.w600,
                  color: _address.isEmpty
                      ? const Color(AppColors.textSecondary)
                      : const Color(AppColors.textPrimary),
                ),
              ),
            ),
            TextButton(
              key: const ValueKey<String>('location-relocate'),
              onPressed: _locating
                  ? null
                  : () => _resolveCurrent(send: false),
              style: TextButton.styleFrom(
                foregroundColor: const Color(AppColors.primary),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                ),
                minimumSize: const Size(44, 44),
              ),
              child: Text(
                '重新定位',
                style: TextStyle(fontSize: AppTypeScale.small.size),
              ),
            ),
          ],
        ),
        if (_relocateError != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              _relocateError!,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: const Color(AppColors.textSecondary),
              ),
            ),
          ),
      ],
    );
  }

  /// 搜索/发送反馈区：搜索中、结果行、错误提示。
  ///
  /// 参数：无。
  /// 返回：反馈区控件。
  Widget _buildSearchFeedback() {
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final poi in _results)
          ListTile(
            key: ValueKey<String>('poi-${poi.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.place_outlined),
            title: Text(poi.name),
            subtitle: Text(
              poi.address,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _finish(
              LocationPayload(
                name: poi.name,
                address: poi.address,
                poiId: poi.id,
              ),
            ),
          ),
        if (_error != null)
          Padding(
            key: const ValueKey<String>('location-error'),
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: const Color(AppColors.errorText),
              ),
            ),
          ),
      ],
    );
  }

  /// 底部主按钮：发送当前位置。
  ///
  /// 参数：无。
  /// 返回：按钮控件。
  Widget _buildSendCurrentButton() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: SizedBox(
        height: 44,
        child: ElevatedButton(
          key: const ValueKey<String>('location-current'),
          onPressed: _locating ? null : () => _resolveCurrent(send: true),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(AppColors.primary),
            disabledBackgroundColor: const Color(AppColors.border),
            foregroundColor: const Color(AppColors.surface),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.full),
            ),
          ),
          child: Text(
            _locating ? '定位中…' : '发送当前位置',
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部拖拽条（与发现页弹层一致，仅视觉提示）。
class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: const Color(0xFFD1D5DB),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// 主色胶囊按钮「地图选点」。
class _MapPickButton extends StatelessWidget {
  const _MapPickButton({required this.onTap});

  /// 点按回调。
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey<String>('location-map-pick'),
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          color: const Color(AppColors.primary),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.place_outlined, size: 16, color: Colors.white),
            const SizedBox(width: AppSpacing.xs),
            Text(
              '地图选点',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
                color: const Color(AppColors.surface),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
