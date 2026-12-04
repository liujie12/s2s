/// 位置选择页（计划 U9；R2 / R10）。
///
/// 两个入口：发送当前位置（高精度定位 + 逆地理）与 POI 搜索候选。
/// 只返回 POI 级载荷（名称 / 地址 / 可空 POI ID），不把坐标带出本页。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design_tokens.dart';
import '../location/amap_degrade.dart';
import '../location/high_accuracy_locator.dart';
import '../location/location_permission.dart';
import '../location/poi_search.dart';
import '../location/reverse_geocode.dart';
import '../location/route_services.dart';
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

/// 位置选择页。
class LocationPickerScreen extends ConsumerStatefulWidget {
  /// 构造位置选择页。
  const LocationPickerScreen({super.key});

  @override
  ConsumerState<LocationPickerScreen> createState() =>
      _LocationPickerScreenState();
}

/// 位置选择页状态。
class _LocationPickerScreenState extends ConsumerState<LocationPickerScreen> {
  final TextEditingController _keyword = TextEditingController();

  List<PoiSuggestion> _results = const <PoiSuggestion>[];
  bool _searching = false;
  bool _locating = false;
  String? _error;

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
    if (keyword.isEmpty) return;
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

  /// 发送当前位置（定位 + 逆地理）。
  ///
  /// 返回：[Future<void>]；权限拒绝、定位失败或逆地理为空时留在本页提示。
  Future<void> _useCurrentLocation() async {
    setState(() {
      _locating = true;
      _error = null;
    });

    if (ref.read(locationPermissionProvider) !=
        LocationPermissionPhase.granted) {
      await ref.read(locationPermissionProvider.notifier).requestPermission();
    }
    if (ref.read(locationPermissionProvider) !=
        LocationPermissionPhase.granted) {
      if (!mounted) return;
      setState(() {
        _locating = false;
        _error = '未获得定位权限，请在系统设置中允许后重试';
      });
      return;
    }

    final fix = await ref.read(highAccuracyLocatorProvider).locate();
    if (fix == null) {
      if (!mounted) return;
      setState(() {
        _locating = false;
        _error = '暂时无法获取当前位置，请搜索地点';
      });
      return;
    }

    final label = await ref.read(reverseGeocodeFnProvider)(
      lat: fix.lat,
      lng: fix.lng,
    );
    if (!mounted) return;
    if (label.isEmpty) {
      setState(() {
        _locating = false;
        _error = '暂时无法获取位置名称，请搜索地点';
      });
      return;
    }
    _finish(
      LocationPayload(name: '我的位置', address: label),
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
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('发送位置')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ElevatedButton.icon(
                key: const ValueKey<String>('location-current'),
                onPressed: _locating ? null : _useCurrentLocation,
                icon: const Icon(Icons.my_location, size: 18),
                label: Text(_locating ? '定位中…' : '发送当前位置'),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('location-search-field'),
                controller: _keyword,
                textInputAction: TextInputAction.search,
                onSubmitted: _search,
                decoration: const InputDecoration(
                  hintText: '搜索地点',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              if (error != null)
                Padding(
                  key: const ValueKey<String>('location-error'),
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    error,
                    style: TextStyle(
                      fontSize: AppTypeScale.caption.size,
                      color: Color(AppColors.errorText),
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: _searching
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.builder(
                        itemCount: _results.length,
                        itemBuilder: (context, index) {
                          final poi = _results[index];
                          return ListTile(
                            key: ValueKey<String>('poi-${poi.id}'),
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
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
