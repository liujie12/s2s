/// 五大分类的**渲染样式**（PRD §1.4.3 色板 / §6.4.2 图标映射表）。
///
/// 为什么与 `listing_category.dart` 分成两个文件：`Color` 与 `IconData` 来自
/// Flutter，而分类枚举需要被聚合模块（`features/map/clustering/`）直接持有 ——
/// 那里刻意保持纯 Dart，好让 POC-A 基准能用 `dart run` 跑（不受渲染与设备干扰）。
/// 把样式留在枚举本体上，等于逼聚合层要么引入 Flutter、要么改用一个 `int` 代传
/// 分类，后者正是「枚举下标被当成服务端叶子类目 ID」这个 release 崩溃隐患的
/// 由来（详细设计 §10.4.1）。
///
/// 拆开后二者的界线是语义而非技术：`clusterThreshold` 参与**计算**故留在业务侧，
/// 色与图标只参与**绘制**故归此处。
///
/// 用法：渲染层 `import 'listing_category_style.dart'`，扩展方法自动可用。
library;

import 'package:flutter/material.dart';

import '../design_tokens.dart';
import 'category_tree.dart';
import 'listing_category.dart';

/// 分类的绘制属性。
extension ListingCategoryStyle on ListingCategory {
  /// 分类原色（PRD §1.4.3）。
  ///
  /// 只用于 Pin 填充、图例圆点等**图形**用途。承载白色文字的底须改用 [deepColor]
  /// —— 原色白字仅 2.54–4.23:1，五类全部不过 WCAG AA 4.5:1（design_tokens.dart:74）。
  Color get color => Color(switch (this) {
    ListingCategory.work => AppCategoryColors.catWork,
    ListingCategory.house => AppCategoryColors.catHouse,
    ListingCategory.vehicle => AppCategoryColors.catVehicle,
    ListingCategory.life => AppCategoryColors.catLife,
    ListingCategory.service => AppCategoryColors.catService,
  });

  /// 分类深色变体，用于承载白字的底。
  Color get deepColor => Color(switch (this) {
    ListingCategory.work => AppCategoryColors.catWorkDeep,
    ListingCategory.house => AppCategoryColors.catHouseDeep,
    ListingCategory.vehicle => AppCategoryColors.catVehicleDeep,
    ListingCategory.life => AppCategoryColors.catLifeDeep,
    ListingCategory.service => AppCategoryColors.catServiceDeep,
  });

  /// 分类图标（PRD §6.4.2 图标映射表，Material Symbols filled）。
  ///
  /// Flutter 内置的 Material Icons 恰好就是 Material Symbols 同一套设计网格，
  /// 故直接取内置常量，不再自带 SVG 资产 —— 自带等于把上游已做过 20/24px
  /// 网格对齐的图形重新描一遍，且日后升级无从同步。
  IconData get icon => switch (this) {
    ListingCategory.work => Icons.work,
    ListingCategory.house => Icons.home,
    ListingCategory.vehicle => Icons.directions_car,
    ListingCategory.life => Icons.volunteer_activism,
    ListingCategory.service => Icons.build,
  };
}

/// 二级分类图标（PRD §6.4.2「二级图标映射表」，2026-10-28 定稿 / 2026-11-08 扩到 25 行）。
///
/// 参数：[leafCategoryId] 服务端叶子类目 ID（如 `10101`）；传 null 表示未知叶子。
/// 返回：该叶子所属二级的字形；叶子未登记或为 null 时返回 null。
///
/// **返回 null 而不兜底成某个字形**：调用方应退回一级图标
/// （[ListingCategoryStyle.icon]），再查不到才用 [neutralCategoryIcon]。
/// 在域层兜底会把「分类树落后」（§16.4 预期内状态）伪装成「图标选错了」。
///
/// 为什么按叶子 ID 查而不是给二级另立枚举：分类树本身只有节点 ID，
/// 再造一套二级枚举等于同一事实两份记录，发布页 / 筛选页还要多一次映射。
///
/// 为什么与一级图标同处一个文件：两者都是「分类 → 绘制属性」的同一职责，
/// 分开放会让渲染层各 import 一处，日后加图标尺寸 token 又要再裂一次。
IconData? l2CategoryIcon(int? leafCategoryId) => leafCategoryId == null
    ? null
    : l2CategoryIconOfMid(midCategoryIdOf(leafCategoryId));

/// 二级分类图标（按二级类目 ID，如 `101`）。
///
/// 与 [l2CategoryIcon] 同一份真源，只是入参粒度不同：地图 Pin 只有叶子 ID，
/// 分类树节点本身就是二级 ID。
///
/// 参数：[midCategoryId] 二级类目 ID；null 或未登记返回 null（理由同上）。
/// 返回：该二级的字形。
IconData? l2CategoryIconOfMid(int? midCategoryId) =>
    midCategoryId == null ? null : categoryIconByName(_l2IconNameByMid[midCategoryId]);

/// 分类图标名 → 字形的**唯一解析入口**（服务端 `category.icon` 的消费点）。
///
/// 键取自 PRD §6.4.2 两表「Material 名」列：一级 5 行 + 二级 25 行
/// （其中 101/402 与一级同形，故实际键 28 个）。
///
/// 参数：[name] 服务端下发的 Material Symbols 名；null 返回 null。
/// 返回：对应字形；未登记名返回 null —— 与 [l2CategoryIcon] 同取向，
///   兜底会把「服务端新增了类目」伪装成「图标选错了」（没人会去查网络层）。
IconData? categoryIconByName(String? name) =>
    name == null ? null : _categoryIconByName[name];

/// 节点图标名：叶子以本地定稿为准，服务端名仅兜底。
///
/// 为什么叶子反过来：`category.icon` 早期迁移把叶子的 icon 填成了父级字形
/// （2026-11-12 真机：车辆下五个叶子全是「巴士」），服务端值不可信；
/// 本地树是随包发布的图标定稿，叶子层级以它为准。
/// 服务端在叶子上仍保留兜底位：本地查不到的**新叶子**仍可用服务端下发的名字。
/// 二级/一级不受影响，依旧服务端优先。
///
/// 参数：`node` 分类节点。
/// 返回：图标名（可能为 null，表示只能用二级/一级字形）。
String? nodeIconName(CategoryNode node) {
  final serverName = node.icon;
  final hasServer = serverName != null && serverName.isNotEmpty;
  if (!node.isLeaf) return hasServer ? serverName : null;
  return localLeafIconNameOf(node.id) ?? (hasServer ? serverName : null);
}

/// 本地树里按叶子 ID 查图标名。
///
/// 为什么需要这层兜底：`/categories/tree` 的 `icon` 来自 `category.icon` 列，
/// 历史迁移（V35）只灌了 ID/名称、没写 icon，服务端对叶子返回 null；
/// 若直接退回二级图标，一屏三级类目会共用同一个字形
/// （2026-11-12 真机可见：车辆下五个叶子全是「巴士」）。
/// 本地树随包发布且与叶子 ID 一一对应，用它兜底可立即恢复区分度。
/// 参数：`leafId` 叶子 ID。返回：图标名；本地无此叶子时为 null。
String? localLeafIconNameOf(int leafId) {
  for (final top in categoryTree) {
    for (final mid in top.children) {
      for (final leaf in mid.children) {
        if (leaf.id == leafId) return leaf.icon;
      }
    }
  }
  return null;
}

/// 节点字形：服务端名 → 本地叶子名 → 二级映射 → 一级枚举 → 中性图标。
///
/// 这个顺序就是数据链路的优先级：服务端下发是**可运营的真源**（改 DB 即生效，
/// 不必发版）；本地映射是离线 / 树版本落后时的兜底；一级枚举只在两者都查不到时用。
///
/// **本地兜底要按层级选入口**：叶子 ID（`10101`）要经 `~/100` 折到二级，
/// 而二级节点自己的 ID（`101`）再除一次会掉到 `1`（一级），查表必然落空 ——
/// 故用 [CategoryNode.isLeaf] 分流，不写死层级阈值。
///
/// 参数：`node` 任意层级分类节点（一级 / 二级 / 叶子）。
/// 返回：绘制用字形（恒非 null）。
IconData nodeIconOf(CategoryNode node) =>
    categoryIconByName(nodeIconName(node)) ??
    (node.isLeaf ? l2CategoryIcon(node.id) : l2CategoryIconOfMid(node.id)) ??
    node.topCategory?.icon ??
    neutralCategoryIcon;

/// 二级 ID → PRD 表里的 Material 名（25 行）。
///
/// 只存名字、不存字形：字形统一由 [_categoryIconByName] 解析，
/// 保证「服务端下发名」与「本地按 ID 兜底」走同一条查表路径，
/// 不会出现两处各写一套 Icons 常量而其中一处漏改。
const Map<int, String> _l2IconNameByMid = {
  101: 'work',
  102: 'work_history',
  103: 'person_search',
  104: 'local_shipping',
  105: 'point_of_sale',
  201: 'apartment',
  202: 'real_estate_agent',
  203: 'hotel',
  204: 'support_agent',
  205: 'business_center',
  301: 'airport_shuttle',
  302: 'car_rental',
  303: 'sell',
  304: 'hail',
  305: 'car_repair',
  401: 'inventory_2',
  402: 'volunteer_activism',
  403: 'search',
  404: 'pets',
  405: 'campaign',
  501: 'cleaning_services',
  502: 'home_repair_service',
  503: 'school',
  504: 'spa',
  505: 'directions_run',
};

/// Material 名 → 字形（PRD §6.4.2 一级 5 行 + 二级 25 行，去重后 28 键）。
///
/// 为什么用字符串键而不是「服务端下发图标号」：契约里 `icon` 本就是
/// Material Symbols 名（数据库设计 `category.icon` 列注释），改名即改配置，
/// 客户端只做「名字 → 内置字形」这一层映射，不引入新编号体系。
const Map<String, IconData> _categoryIconByName = {
  // 一级（§6.4.2 图标映射表）
  'work': Icons.work,
  'home': Icons.home,
  'directions_car': Icons.directions_car,
  'volunteer_activism': Icons.volunteer_activism,
  'build': Icons.build,
  // 二级（§6.4.2 二级图标映射表，2026-10-28 定稿 / 2026-11-08 扩到 25 行）
  'work_history': Icons.work_history,
  'person_search': Icons.person_search,
  'local_shipping': Icons.local_shipping,
  'point_of_sale': Icons.point_of_sale,
  'apartment': Icons.apartment,
  'real_estate_agent': Icons.real_estate_agent,
  'hotel': Icons.hotel,
  'support_agent': Icons.support_agent,
  'business_center': Icons.business_center,
  'airport_shuttle': Icons.airport_shuttle,
  'car_rental': Icons.car_rental,
  'sell': Icons.sell,
  'hail': Icons.hail,
  'car_repair': Icons.car_repair,
  'inventory_2': Icons.inventory_2,
  'pets': Icons.pets,
  'campaign': Icons.campaign,
  'cleaning_services': Icons.cleaning_services,
  'home_repair_service': Icons.home_repair_service,
  'school': Icons.school,
  'spa': Icons.spa,
  'directions_run': Icons.directions_run,
  'search': Icons.search,
  'restaurant': Icons.restaurant,
  'storefront': Icons.storefront,
  'security': Icons.security,
  'precision_manufacturing': Icons.precision_manufacturing,
  'today': Icons.today,
  'calendar_view_week': Icons.calendar_view_week,
  'schedule': Icons.schedule,
  'local_activity': Icons.local_activity,
  'inventory': Icons.inventory,
  'newspaper': Icons.newspaper,
  'assignment_ind': Icons.assignment_ind,
  'badge': Icons.badge,
  'more_time': Icons.more_time,
  'moving': Icons.moving,
  'local_taxi': Icons.local_taxi,
  'delivery_dining': Icons.delivery_dining,
  'forklift': Icons.forklift,
  'local_police': Icons.local_police,
  'trending_up': Icons.trending_up,
  'call': Icons.call,
  'chat': Icons.chat,
  'headset_mic': Icons.headset_mic,
  'reviews': Icons.reviews,
  'bedroom_parent': Icons.bedroom_parent,
  'single_bed': Icons.single_bed,
  'villa': Icons.villa,
  'door_front_door': Icons.door_front_door,
  'bed': Icons.bed,
  'groups': Icons.groups,
  'travel_explore': Icons.travel_explore,
  'person_add': Icons.person_add,
  'holiday_village': Icons.holiday_village,
  'cottage': Icons.cottage,
  'calendar_view_day': Icons.calendar_view_day,
  'night_shelter': Icons.night_shelter,
  'location_city': Icons.location_city,
  'gavel': Icons.gavel,
  'fact_check': Icons.fact_check,
  'home_work': Icons.home_work,
  'request_quote': Icons.request_quote,
  'store': Icons.store,
  'business': Icons.business,
  'warehouse': Icons.warehouse,
  'local_parking': Icons.local_parking,
  'two_wheeler': Icons.two_wheeler,
  'handyman': Icons.handyman,
  'local_car_wash': Icons.local_car_wash,
  'tire_repair': Icons.tire_repair,
  'format_paint': Icons.format_paint,
  'settings_suggest': Icons.settings_suggest,
  'health_and_safety': Icons.health_and_safety,
  'child_care': Icons.child_care,
  'devices': Icons.devices,
  'checkroom': Icons.checkroom,
  'hiking': Icons.hiking,
  'pan_tool': Icons.pan_tool,
  'diversity_3': Icons.diversity_3,
  'swap_horiz': Icons.swap_horiz,
  'hardware': Icons.hardware,
  'manage_search': Icons.manage_search,
  'record_voice_over': Icons.record_voice_over,
  'shopping_cart': Icons.shopping_cart,
  'help': Icons.help,
  'thumb_up': Icons.thumb_up,
  'soap': Icons.soap,
  'sanitizer': Icons.sanitizer,
  'local_laundry_service': Icons.local_laundry_service,
  'escalator_warning': Icons.escalator_warning,
  'pregnant_woman': Icons.pregnant_woman,
  'av_timer': Icons.av_timer,
  'carpenter': Icons.carpenter,
  'plumbing': Icons.plumbing,
  'lock_open': Icons.lock_open,
  'water_damage': Icons.water_damage,
  'menu_book': Icons.menu_book,
  'cast_for_education': Icons.cast_for_education,
  'translate': Icons.translate,
  'workspace_premium': Icons.workspace_premium,
  'fitness_center': Icons.fitness_center,
  'face_retouching_natural': Icons.face_retouching_natural,
  'brush': Icons.brush,
  'back_hand': Icons.back_hand,
  'content_cut': Icons.content_cut,
  'healing': Icons.healing,
  'markunread_mailbox': Icons.markunread_mailbox,
  'directions_walk': Icons.directions_walk,
  'shopping_bag': Icons.shopping_bag,
  'assignment': Icons.assignment,
  'elderly': Icons.elderly,
};

/// 分类树查表失败时的中性配色（详细设计 §10.4.1 第 3 步的降级取向）。
/// 用途：`topCategoryOf` 返回 `null`（本地分类树版本落后于服务端数据，
/// §16.4 明确规定这是**预期内状态**、不报错）时，Pin 仍要画出来。
///
/// 为什么必须有这个常量、而不让调用方各自挑一个灰：**不能兜底成某个真实分类色**。
/// 兜底成蓝色会让「分类树过期」这个数据问题伪装成「配色错了」的设计问题 ——
/// 后者没人会去查网络层。用一个明显不属于五色板的中性灰，异常态才看得出来。
Color get neutralCategoryColor => Color(AppColors.textSecondary);

/// 分类树查表失败时的中性图标。
///
/// `help_outline` 而非某个分类图标：同上，要让「未知」看起来就是未知。
const IconData neutralCategoryIcon = Icons.help_outline;

/// 类目 ID → 图标资产 id，**叶子优先**（I1b 全量 152 枚字形）。
///
/// 优先级：叶子自身 → 所属二级 → 所属一级。三者都没有（服务端新增了未登记的
/// 类目）返回 null，渲染层显性降级为 [neutralCategoryIcon] —— 与 [nodeIconOf]
/// 同取向：兜底成某个真实分类的字形会把「分类树落后」（§16.4 预期内状态）
/// 伪装成「图标选错了」。
///
/// **只给发布选择器的叶子列用**。其余表面（列表徽标 / 地图 Pin / 筛选 chip /
/// 详情）按方案的范围说明取二级字形（见 [midCategoryIconIdOf]）：叶子列是
/// 18–24px 的密集列表，需要靠叶子字形区分「同二级下的哪一项」；
/// 而地图 Pin 只有 24px 字形，122 枚叶子全量预热的代价也远高于收益。
///
/// 为什么以 id 为键而不是沿用 Material 图标名：I1 改判后字形来自
/// Phosphor 资产，资产文件名就是类目 id；再维护一份「名字 → 资产」表等于
/// 同一事实两份记录，服务端改 `category.icon` 时本地漏改一处就会静默错位。
///
/// 参数：[categoryId] 任意层级类目 ID（叶子 `10101` / 二级 `101` / 一级 `1`）。
/// 返回：图标 id；入参为 null 或本地未登记时为 null。
int? categoryIconIdOf(int? categoryId) {
  if (categoryId == null) return null;
  // 一级：编号 1..5（§2.4），5 枚资产恒定存在。
  if (categoryId >= 1 && categoryId <= 5) return categoryId;
  // 叶子：自身有资产优先，保证同二级内的叶子可区分。
  if (_leafIconIds.contains(categoryId)) return categoryId;
  return midCategoryIconIdOf(categoryId);
}

/// 类目 ID → **所属二级**的图标 id（叶子一律折到二级）。
///
/// 列表徽标、地图 Pin、筛选 chip、详情卡都用这一档：I1 的范围说明明确
/// 「二级出现在这四处，叶子只出现在发布选择器」。这样也把地图画布层
/// 需要预热的组合数压在 25 枚二级 × 2 种颜色以内，不随叶子数量增长。
///
/// 参数：[categoryId] 任意层级类目 ID（叶子 `10101` / 二级 `101` / 一级 `1`）。
/// 返回：二级图标 id；二级未登记时回落一级；都查不到返回 null。
int? midCategoryIconIdOf(int? categoryId) {
  if (categoryId == null) return null;
  if (categoryId >= 1 && categoryId <= 5) return categoryId;
  final int mid = categoryId < 10000 ? categoryId : categoryId ~/ 100;
  if (_midIconIds.contains(mid)) return mid;
  final int top = mid ~/ 100;
  return _topIconIdRange.contains(top) ? top : null;
}

/// 一级大类 → 图标 id（工作 1 / 房屋 2 / 车辆 3 / 生活 4 / 服务 5）。
///
/// 用显式 switch 而不是 `category.index + 1`：枚举顺序一旦调整，下标写法
/// 不会报编译错误，只会让五类图标整体串一位（同 `category_tree.dart` 的取向）。
///
/// 参数：[category] 一级大类。
/// 返回：对应图标 id。
int categoryTopIconIdOf(ListingCategory category) => switch (category) {
  ListingCategory.work => 1,
  ListingCategory.house => 2,
  ListingCategory.vehicle => 3,
  ListingCategory.life => 4,
  ListingCategory.service => 5,
};

/// 渲染入口（非发布选择器）：二级字形优先，未登记时回落一级大类。
///
/// 参数：
/// - [leafCategoryId] 叶子类目 ID（可为空：地图聚合簇、加载中的详情）；
/// - [topCategory] 一级大类（叶子 ID 查不到时的兜底）。
/// 返回：图标 id；两者都无对应资产时为 null（渲染层退中性图标）。
int? midCategoryIconIdFor({
  int? leafCategoryId,
  ListingCategory? topCategory,
}) =>
    midCategoryIconIdOf(leafCategoryId) ??
    (topCategory == null ? null : categoryTopIconIdOf(topCategory));

/// 一级类目编号区间（§2.4：工作 1 / 房屋 2 / 车辆 3 / 生活 4 / 服务 5）。
const Set<int> _topIconIdRange = {1, 2, 3, 4, 5};

/// 已出图的二级类目 ID（25 枚）。
const Set<int> _midIconIds = {
  101, 102, 103, 104, 105,
  201, 202, 203, 204, 205,
  301, 302, 303, 304, 305,
  401, 402, 403, 404, 405,
  501, 502, 503, 504, 505,
};

/// 已出图的叶子类目 ID（122 枚，I1b 验收页全量）。
const Set<int> _leafIconIds = {
  10101, 10102, 10103, 10104, 10105, 10106,
  10201, 10202, 10203, 10204, 10205, 10206,
  10301, 10302, 10303,
  10401, 10402, 10403, 10404, 10405,
  10501, 10502, 10503, 10504, 10505,
  20101, 20102, 20103, 20104, 20105, 20106,
  20201, 20202, 20203,
  20301, 20302, 20303,
  20401, 20402, 20403,
  20501, 20502, 20503, 20504, 20505, 20506,
  30101, 30102, 30103, 30104, 30105,
  30201, 30202, 30203, 30204, 30205,
  30301, 30302, 30303, 30304, 30305,
  30401, 30402, 30403,
  30501, 30502, 30503, 30504, 30505, 30506,
  40101, 40102, 40103, 40104, 40105, 40106,
  40201, 40202, 40203, 40204,
  40301, 40302,
  40401, 40402, 40403, 40404, 40405,
  40501, 40502, 40503,
  50101, 50102, 50103, 50104, 50105, 50107, 50108, 50109,
  50201, 50202, 50203, 50204, 50205, 50206,
  50301, 50302, 50303, 50304, 50305, 50306,
  50401, 50402, 50403, 50404, 50405, 50406,
  50501, 50502, 50503, 50504, 50505, 50506,
};
