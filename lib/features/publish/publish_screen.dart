/// 发布页（PRD §5.4.1 八段表单 / §5.7 实现逻辑 / §5.8 边界表，页面 ID：publish-screen）。
///
/// 它是「发布」这条主闭环的入口，也是分类树（条目 [71]）与模板引擎
/// （`domain/publish_template.dart`）的第一个真实消费方。
///
/// **校验不写在本文件**：全部收在 [PublishFormState.blocker]。页面只做两件事 ——
/// 把输入回写进状态、把 blocker 的文案显示出来。这样「填完了按钮还是灰的」
/// 这类问题可以在单测里定位，而不是靠手点复现。唯一的例外是
/// [PublishBlocker.templateLoading]：模板拉取是异步事态，进不了同步 blocker
/// 链，由本页在 [PublishFormState.templatePending] 时合成（[124] B3）。
///
/// **§5.4.1 八段中的降级项，及原因**：
/// ① **第 2 段位置**：「使用当前位置」已接真 —— 从 [locationFixProvider]（本次
/// 会话最优定位点）
///    取 GCJ-02 坐标写入表单（`POST /posts` 契约要求 `lng`/`lat` 必填，
///    坐标随载荷上送）；「地图选点」已接真（全屏模态 `map_selector_screen`），
///    拖动准星微调并把坐标与可选门牌号回写表单。
/// ② **第 6 段媒体**：[B2-11] 已由占位转真（见 `media_section.dart`）——
///    选图（`image_picker`）→ OSS 直传 → commit，成功后的 mediaId 进
///    [PublishFormState.mediaIds] 随载荷上送。本轮**仅图片**（视频待单列）。
///
/// **本轮不做的两条产品能力**（说明文档本轮「不做」清单已列）：
/// - **记忆机制**（§5.7）：需云端存「user_id + category_leaf_id」的上次值。
///   模板里已留 `memoryHint` 展示位，本页照常渲染「上次：…」那行版面，
///   但值来自模板常量而非真实历史 —— 文案里不写「记忆带入」以免误认。
/// - **未实名每日 1 条 + 先发后审受限态**（§5.8 首行 / §3.7）：判定与计数都在
///   服务端，客户端自计的次数清缓存即失效，做出来是个假门槛。
///
/// **[B2-8] 三态入口与本地草稿**：
/// - **编辑态**（[PublishScreenArgs.editPostId] 非空）：表单由「我的发布」的
///   卡片经 `GET /posts/{id}` 预填，提交走 `PATCH /posts/{id}`，成功后 `pop(true)`
///   回列表刷新（**不进完成页**）。编辑态联系方式留空（明文不回显，服务端保留
///   原密文），故本地闸门对该态跳过 [PublishBlocker.noContact]。
/// - **重发态**：由「我的发布」经 `POST /posts/{id}/repost` 取草稿预填，属
///   **新建语义**（提交走 `POST /posts`），不传编辑参数。
/// - **本地草稿**（PRD §8.7，见 `draft_store.dart`）：仅新建/重发态启用 ——
///   进入时若本地有草稿则恢复，表单变更 3 秒防抖自动保存，提交成功后清空，
///   退出且未提交则询问「是否保存」。编辑态的连续性由服务端权威数据保证，
///   本地草稿对其无复用价值，故编辑态不存、不恢复草稿。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../design_tokens.dart';
import '../../domain/car_options.dart';
import '../../domain/category_tree.dart';
import '../../widgets/pressable.dart';
import '../../domain/publish_template.dart';
import '../../domain/route_pair.dart';
import '../../nfr_constants.dart';
import '../../core/network/api_exception.dart';
import '../../core/text/route_label.dart';
import '../../router/app_router.dart';
import '../auth/auth_repository.dart';
import '../cert/cert_picker.dart';
import '../detail/post_detail_provider.dart';
import '../location/high_accuracy_locator.dart';
import '../location/location_center.dart';
import '../location/location_permission.dart';
import '../location/reverse_geocode.dart';
import '../post/post_dto.dart';
import '../post/post_repository.dart';
import 'depart_time_field.dart';
import 'draft_store.dart';
import 'map_selector_screen.dart';
import 'media_section.dart';
import 'option_field.dart';
import 'plate_field.dart';
import 'precheck_sheet.dart';
import 'publish_agreement.dart';
import 'publish_form_state.dart';
import 'publish_screen_args.dart';
import 'publish_template_provider.dart';

/// 已选位置时的展示文案（§5.4.1 第 2 段）。
///
/// 不展示具体地名：本轮无逆地理编码（`address` 不上送，见
/// `PublishFormState.postDraftPayload`），凭空拼一个「XX 小区南门」
/// 会让验收误以为地名解析已接通。
const String _currentLocationLabel = '已使用当前位置';

/// 草稿恢复提示的停留时长（2026-11-01 用户反馈：默认 4s 太长，盖住首屏字段）。
const Duration _kDraftRestoredSnackDuration = Duration(milliseconds: 1500);

/// 发布页。
class PublishScreen extends ConsumerStatefulWidget {
  /// 构造发布页。
  ///
  /// 参数：[args] 页面入参（初始表单 + 编辑态信息，见 [PublishScreenArgs]）。
  ///   生产由路由经 `extra` 透传；不传则为一张空白新建表单。
  const PublishScreen({super.key, this.args = const PublishScreenArgs()});

  /// 页面入参（新建/重发/编辑三态共用）。
  final PublishScreenArgs args;

  @override
  ConsumerState<PublishScreen> createState() => _PublishScreenState();
}

class _PublishScreenState extends ConsumerState<PublishScreen> {
  late PublishFormState _form = widget.args.initialForm;

  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _priceCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _contactCtrl = TextEditingController();

  /// 模板文本类字段的控制器，key 同 [TemplateFieldSpec.key]。
  ///
  /// 按需创建而非随模板一次性建好：换分类会换掉整组字段，
  /// 预建的控制器在新模板里无人使用，dispose 时也容易漏。
  final Map<String, TextEditingController> _templateCtrls = {};

  /// 草稿自动保存的防抖计时器（仅新建/重发态启用；见文件头）。
  Timer? _autosaveTimer;

  /// 本次提交是否已成功（成功后不再触发退出保存询问、不再自动保存）。
  bool _submitted = false;

  /// 用户是否亲手拨过「查看联系方式需申请」开关。
  ///
  /// 拨过之后就不再按「联系方式非空」自动改值 —— 否则用户刚关掉、下一个字符
  /// 又被自动打开，开关会和用户拧着来。
  bool _applySwitchTouched = false;

  /// 编辑目标帖子 ID；null 表示新建/重发态。
  int? get _editPostId => widget.args.editPostId;

  /// 是否处于编辑态（提交走 `PATCH /posts/{id}`）。
  bool get _isEditing => _editPostId != null;

  @override
  void initState() {
    super.initState();
    // 用初始表单回填文本控制器：新建态为空白、重发/编辑态为预填内容。
    // 缺了这一步，预填表单的标题/价格等虽在状态里，输入框却是空的
    //（历史只把状态与控制器分离在「用户输入」路径上同步）。
    _syncControllersFromForm();
    // 新建/重发态尝试恢复本地草稿（编辑态不恢复，见文件头）。
    if (!_isEditing) {
      unawaited(_restoreDraftThenLocate());
    } else {
      // 编辑态：历史帖一般已有坐标；缺失时补一次当前位置，避免位置段空着
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_autoLocateIfMissing());
      });
    }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _titleCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    _contactCtrl.dispose();
    for (final c in _templateCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// 把当前表单回填到各文本控制器（仅初始一次性，不做双向绑定）。
  ///
  /// 返回：void。
  void _syncControllersFromForm() {
    _titleCtrl.text = _form.title;
    _priceCtrl.text = _form.priceText;
    _descCtrl.text = _form.description;
    _contactCtrl.text = _form.contact;
  }

  /// 更新表单并登记草稿自动保存（所有表单变更的统一入口）。
  ///
  /// 参数：[next] 新表单快照。
  /// 返回：void。
  void _updateForm(PublishFormState next) {
    setState(() => _form = next);
    _scheduleAutosave();
  }

  /// 联系方式输入的处理：号码非空时把「查看联系方式需申请」默认打开。
  ///
  /// 2026-11-01 口径变更（原为默认关闭、维持一键取号）：号码一旦填上就默认可
  /// 申请，保护用户隐私。两条不自动改值的例外：
  /// - 用户亲手拨过开关（[ _applySwitchTouched ]）——不跟用户拧着来；
  /// - 编辑态——服务端回填的策略优先，改一个字不该翻掉原帖策略。
  ///
  /// 参数：[value] 输入框当前值。
  /// 返回：void。
  void _onContactChanged(String value) {
    final autoApply = !_applySwitchTouched && !_isEditing;
    _updateForm(
      _form.copyWith(
        contact: value,
        contactApplyRequired:
            autoApply ? value.trim().isNotEmpty : _form.contactApplyRequired,
      ),
    );
  }

  /// 登记一次草稿自动保存（3 秒防抖；编辑态不存草稿）。
  ///
  /// 返回：void。
  void _scheduleAutosave() {
    if (_isEditing) return;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(kDraftAutosaveInterval, () {
      unawaited(ref.read(draftStoreProvider).save(DraftSnapshot.of(_form)));
    });
  }

  /// 进入发布页时若本地有草稿则恢复（仅新建/重发态调用）。
  ///
  /// 返回：[Future<void>]；无草稿则不动作。
  Future<void> _restoreDraftIfAny() async {
    final snapshot = await ref.read(draftStoreProvider).load();
    if (!mounted || snapshot == null) return;
    setState(() {
      _form = snapshot.form;
      _titleCtrl.text = snapshot.form.title;
      _priceCtrl.text = snapshot.form.priceText;
      _descCtrl.text = snapshot.form.description;
      _contactCtrl.text = snapshot.form.contact;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已恢复上次未发布的草稿'),
        duration: _kDraftRestoredSnackDuration,
      ),
    );
  }

  /// 新建/重发态：先恢复草稿，再按需补默认位置。
  ///
  /// 顺序不能反 —— 先定位再恢复草稿的话，草稿里已选好的坐标会被刚采集的点覆盖。
  ///
  /// 返回：[Future<void>]，两步都完成后结束。
  Future<void> _restoreDraftThenLocate() async {
    await _restoreDraftIfAny();
    if (!mounted) return;
    await _autoLocateIfMissing();
  }

  /// 位置段的默认值：表单还没有坐标时静默采集一次当前位置。
  ///
  /// 静默（不弹「正在获取定位」）是因为这是进入页面的自动补全，不是用户动作；
  /// 失败也不打扰，用户随时可以点「使用当前位置」手动触发。
  ///
  /// **不引入延时**：定位权限在 App 启动流程里就已判定，进入发布页时状态是
  /// 确定的；加一个 timer 既等不到新状态，还会在 widget 测试里留下 pending
  /// timer（`A Timer is still pending`）。
  ///
  /// 返回：[Future<void>]；已选位置或未授权时直接返回。
  Future<void> _autoLocateIfMissing() async {
    if (!mounted || _form.hasLocation || _locating) return;
    if (ref.read(locationPermissionProvider) !=
        LocationPermissionPhase.granted) {
      return;
    }
    await _useCurrentLocation(quiet: true);
  }

  /// 表单是否含有值得保存的内容（决定退出时是否弹「是否保存」）。
  ///
  /// 返回：[bool]；全空表单（用户只是打开又退出）不弹问。
  bool _hasDraftContent() {
    final f = _form;
    return f.leafCategoryId != null ||
        f.title.trim().isNotEmpty ||
        f.description.trim().isNotEmpty ||
        f.contact.trim().isNotEmpty ||
        f.mediaIds.isNotEmpty ||
        f.lng != null ||
        f.lat != null ||
        f.routePair != null ||
        f.templateValues.values.any((v) => v.trim().isNotEmpty);
  }

  /// 处理返回/退出：未提交且有内容时询问是否保存草稿，再退出。
  ///
  /// 返回：[Future<void>]。
  Future<void> _handleExit() async {
    final router = GoRouter.of(context);

    if (_isEditing || _submitted || !_hasDraftContent()) {
      _autosaveTimer?.cancel();
      router.canPop() ? router.pop() : router.go(AppRoutes.home);
      return;
    }

    final keep = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: const Text('有未发布草稿，是否保存？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('不保存'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _autosaveTimer?.cancel();
    if (keep == true) {
      await ref.read(draftStoreProvider).save(DraftSnapshot.of(_form));
    } else {
      await ref.read(draftStoreProvider).clear();
    }
    if (!mounted) return;
    router.canPop() ? router.pop() : router.go(AppRoutes.home);
  }

  /// 组装按钮闸门（模板异步闸门优先，编辑态跳过发布仪式闸门）。
  ///
  /// 返回：[PublishBlocker?]；null 表示可提交。
  PublishBlocker? _effectiveBlocker() {
    final base = _form.templatePending
        ? PublishBlocker.templateLoading
        : _form.blocker;
    if (!_isEditing) return base;
    // 编辑态跳过「发布仪式」闸门：该帖当初已按协议发布，编辑不要求重勾。
    // （联系方式已改为选填，不再需要针对 noContact 做豁免。）
    if (base == PublishBlocker.agreementUnchecked) {
      return null;
    }
    return base;
  }

  /// 当前是否可提交（含编辑态联系方式豁免）。
  bool get _canSubmit => _effectiveBlocker() == null;

  /// 打开分类级联选择器并接收叶子 ID（§5.4.2）。
  Future<void> _pickCategory() async {
    final leafId = await context.push<int>(
      AppRoutes.categorySelector,
      extra: _form.leafCategoryId,
    );
    if (leafId == null || !mounted) return;
    setState(() {
      // 用 withCategory 而非 copyWith：换分类要连带清掉旧模板字段值
      // （理由见 publish_form_state.dart 的 withCategory 注释）。
      _form = _form.withCategory(leafId);
      // 控制器也要一起清，否则输入框里还留着上一个模板的文字，
      // 而状态里已经是空 —— 用户看到有字，按钮却说「模板必填项未填完」。
      for (final c in _templateCtrls.values) {
        c.dispose();
      }
      _templateCtrls.clear();
    });
    _scheduleAutosave();
  }

  /// 取（或懒建）某个模板字段的控制器。
  ///
  /// 参数 [key] 字段键。返回该字段的控制器，首次调用时用当前值初始化。
  TextEditingController _templateCtrl(String key) {
    return _templateCtrls.putIfAbsent(
      key,
      () => TextEditingController(text: _form.templateValues[key] ?? ''),
    );
  }

  void _setTemplateValue(String key, String value) {
    _updateForm(
      _form.copyWith(templateValues: {..._form.templateValues, key: value}),
    );
  }

  /// 提交发布（§5.5 S6 / §5.8「强制认证拦截」/ §12.3 precheck）。
  ///
  /// 顺序：本地必填闸门 → 登录引导 → 本地资质拦截 → 服务端 precheck
  ///（[124] B4，提前暴露服务端口径阻断项）→ 通过后进完成页
  ///（正式 `POST /posts` 为 B5 接线）。
  Future<void> _submit() async {
    if (!_canSubmit || _precheckInFlight) return;
    final router = GoRouter.of(context);

    // 未登录先引导登录（§5.5 S1「或首次弹未登录引导」）。
    // 放在资质判定之前：没有用户身份就无从判断他持有哪些资质。
    if (!ref.read(isLoggedInProvider)) {
      final ok = await router.push<bool>(AppRoutes.login);
      if (!mounted || ok != true) return;
    }

    // 2026-11-01：认证要求全部取消，发布前不再做资质拦截
    //（原 §5.8「强制认证拦截」分支已移除）。

    // [124] B4：提交前 precheck。填完长表单才在 POST /posts 被打回是
    // 最挫败的路径；precheck 把服务端口径（敏感词/图片/禁发/资质/
    // 未实名上限）提前到提交前，blocks 一次性给全不逐条打断。
    setState(() => _precheckInFlight = true);
    // 单一出口：成功、阻断、传输错、乃至任何未预期异常，都必须在 finally 里
    // 复位 [_precheckInFlight]。历史缺陷：precheck 段的 try 没有 finally，
    // 一旦 precheck 抛出非 ApiException，标志便永不归位——发布按钮被永久禁用
    // 且不显示任何原因（用户侧表现为「点了没反应」）。
    try {
      final result = await ref
          .read(postRepositoryProvider)
          .precheck(_form.postDraftPayload());
      if (!mounted) return;
      if (!result.passed) {
        await _showPrecheckBlocks(result.blocks);
        return;
      }

      // [125] B5 / [B2-8]：正式提交。precheck 与写接口之间的时间差内服务端
      // 口径可能变化（如审核策略调整），仍可能回发布阻断五码——按同款弹层
      // 处理（复用动作入口），其余错误按 §11.4 提示。
      // 编辑态走 PATCH（须带 version，contact 留空 = 保留原密文）；
      // 新建/重发态走 POST。两者回执字段子集同构（PostCreatedDto）。
      try {
        if (_isEditing) {
          await ref.read(postRepositoryProvider).updatePost(
                _editPostId!,
                <String, Object?>{
                  ..._form.postDraftPayload(),
                  'version': widget.args.editVersion,
                  // 资质栏整体替换：编辑态总是上送（空列表 = 取消全部挂载）
                  'cert_ids': _form.certIds,
                  // 有效期可改（2026-11-08）：显式上送，空/缺省会让服务端按「不改」处理。
                  'validity': _form.validity,
                  // 联系方式策略显式上送：改回 false 即恢复一键取号（R23 不收回已同意者）。
                  'contact_apply_required': _form.contactApplyRequired,
                },
              );
        } else {
          // `cert_ids` / `contact_apply_required` 只在 `PostCreateRequest` 上：
          // precheck 的载荷 schema 没有这两个键，故在这里补，不塞进 `postDraftPayload`。
          final payload = _form.postDraftPayload();
          if (_form.certIds.isNotEmpty) payload['cert_ids'] = _form.certIds;
          // validity 只在 POST 上有（precheck 的 PostDraft 无此键），与 cert_ids 同法补。
          // 总是显式上送：常驻是 bool 派生值，不依赖服务端缺省来解释「未勾选」。
          payload['validity'] = _form.validity;
          // 只在开启时上送：新建的缺省就是 false（一键取号），不上送可让
          // POST 载荷与 precheck 完全同源（契约门禁与既有测试都按同源断言）。
          // 编辑态则总是上送 —— 否则「改回不需要申请」这个关闭动作会被忽略（R23）。
          if (_form.contactApplyRequired) {
            payload['contact_apply_required'] = true;
          }
          await ref.read(postRepositoryProvider).createPost(payload);
        }
      } catch (error) {
        // 必须用 asApiException 归一：拦截器以 `DioException(error: ApiException)`
        // 抛出业务错误（envelope_interceptor 的 reject 语义），裸 `on ApiException`
        // 永远匹配不上 —— 真机表现就是「点发布按钮闪一下、什么都没发生」。
        if (!mounted) return;
        final api = asApiException(error);
        if (_isPublishBlockCode(api.code.code)) {
          await _showPrecheckBlocks([
            PrecheckBlockDto(code: api.code.code, message: api.message),
          ]);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(api.uiMessage)),
          );
        }
        return;
      }

      // TODO([130] 埋点队列)：post_published 事件入队（事件体 interaction_id
      // 取本次提交交互、ts 取此刻毫秒精度）；队列与上报实现属 [130]，
      // 本轮只留调用点，不引入 TrackReporter 依赖。

      // 提交已成功：置位以关闭退出二次确认，并撤销待触发的自动保存。
      _submitted = true;
      _autosaveTimer?.cancel();
      if (!_isEditing) {
        // 草稿已被本次发布消费，清掉避免下次进页面又被恢复。
        await ref.read(draftStoreProvider).clear();
      }
      if (!mounted) return;
      if (_isEditing) {
        // 编辑可能改动媒体/属性：详情 provider 非 autoDispose，不失效会继续
        // 展示编辑前的旧数据（2026-10-18 真机：3 张图只显示 1 张）。
        ref.invalidate(postDetailProvider(_editPostId!));
        // 编辑成功回「我的发布」并刷新（pop(true)），**不进完成页** ——
        // 完成页是「新发布」的闭环，编辑没有「发布成功」这一步。
        router.canPop() ? router.pop(true) : router.go(AppRoutes.myPublish);
      } else {
        // 发布成功进完成页（带上表单快照供完成页算 §9.8 档位）。
        router.push(
          AppRoutes.publishSuccess,
          extra: _form,
        );
      }
    } catch (error) {
      // precheck 链路失败（传输/信封错误）与「校验不通过」是两种语义：
      // 后者在 blocks 里（上方弹层），前者按 §11.4 唯一格式提示，
      // 不静默进完成页。归一同样走 asApiException（见内层 catch 注释）。
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(asApiException(error).uiMessage)),
        );
      }
    } finally {
      if (mounted) setState(() => _precheckInFlight = false);
    }
  }

  /// 是否为发布阻断五码（40901/40902/40302/40303/40304，§12.5）。
  ///
  /// precheck 的 blocks 与 POST 的错误码共用这五码语义，POST 侧收到
  /// 时复用阻断弹层（含 40302/40304 动作入口）。
  ///
  /// 参数 [code] 信封错误码数值。
  /// 返回：[bool] 五码之一为 true。
  bool _isPublishBlockCode(int code) =>
      code == 40901 || code == 40902 || code == 40302 || code == 40303 || code == 40304;

  /// precheck 进行中标志（防重入）：网络往返期间主按钮仍可点，
  /// 双发请求虽无害（不写库）但会弹两次结果，且用户无从知道第一次
  /// 还在路上。
  bool _precheckInFlight = false;

  /// 弹出 precheck 阻断项列表（[124] B4）。
  ///
  /// 参数 [blocks] 服务端一次性给全的阻断项（契约语义「不逐条打断
  /// 用户」—— 这里也一次性列全，不逐条弹）。
  /// 返回：[Future]，弹层关闭时完成。
  Future<void> _showPrecheckBlocks(List<PrecheckBlockDto> blocks) {
    // 40302 双语义：未绑手机号时动作入口应为「去绑定」而非「去认证」
    final phoneBound = ref.read(authSessionProvider)?.phoneBound ?? true;
    return showPrecheckBlocks(context, blocks, phoneBound: phoneBound);
  }

  /// 单次高精度定位进行中的防重入标记。
  bool _locating = false;

  /// 采集当前位置写入表单（§5.4.1 第 2 段「使用当前位置」）。
  ///
  /// 先拉起一次高精度定位（[locateForPublish]，5s 窗口取最优点）；失败则退化到
  /// 本次会话最优点（[readPublishCoordinate]），两者都没有才提示失败。
  /// 坐标写入 [PublishFormState.lng]/[PublishFormState.lat] —— 位置是否就绪
  /// 以坐标为准（见 `PublishFormState.hasLocation`）。
  ///
  /// **为什么先判权限**：未授权时不会有任何有效定位点，不能塞假点把
  /// [PublishBlocker.noLocation] 蒙过去；已授权但尚未取到点则提示稍候。
  /// @param quiet 自动补全场景传 true：不弹「正在定位 / 定位失败」提示，
  ///        失败即静默放弃，由用户手动点按钮重试
  Future<void> _useCurrentLocation({bool quiet = false}) async {
    if (ref.read(locationPermissionProvider) != LocationPermissionPhase.granted) {
      if (!quiet) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先开启定位权限，再使用当前位置')),
        );
      }
      return;
    }
    if (_locating) return;
    _locating = true;
    if (!quiet) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('正在获取高精度定位…')),
      );
    }
    try {
      final high = await locateForPublish(ref);
      if (!mounted) return;
      final coordinate = high != null
          ? (lat: high.lat, lng: high.lng)
          : readPublishCoordinate(ref);
      if (coordinate == null) {
        if (!quiet) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('定位失败，请到开阔处重试')),
          );
        }
        return;
      }
      _updateForm(_form.copyWith(lng: coordinate.lng, lat: coordinate.lat));
      if (high == null && !quiet) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('高精度定位未成功，已使用最近定位点')),
        );
      }
      // 位置名称用于用户核对；逆地理失败不阻断发布（只在位置段显示「已使用当前位置」）。
      final label = await reverseGeocodeLabel(
        lat: coordinate.lat,
        lng: coordinate.lng,
      );
      if (!mounted || label.isEmpty) return;
      _updateForm(_form.copyWith(locationLabel: label));
    } finally {
      _locating = false;
    }
  }

  /// 打开地图选点模态并把选点结果写回表单（§5.4.1 第 2 段「地图选点」）。
  ///
  /// 入参带上当前坐标与门牌号，模态里可直接微调；返回 null 表示用户取消，
  /// 此时不改动表单。
  ///
  /// 返回：void。
  Future<void> _pickOnMap() async {
    final result = await context.push<MapPickResult>(
      AppRoutes.mapSelector,
      extra: MapSelectorArgs(
        lat: _form.lat,
        lng: _form.lng,
        doorNumber: _form.doorNumber,
      ),
    );
    if (result == null || !mounted) return;
    _updateForm(
      _form.copyWith(
        lng: result.lng,
        lat: result.lat,
        locationLabel: result.address,
        doorNumber: result.doorNumber,
      ),
    );
  }

  /// 打开起终点选择页并把回传结果写进表单（R1 / U3）。
  ///
  /// 入参带上当前起终点用于回填两行；返回 null 表示用户取消或返回 ——
  /// 此时表单保留进入前的值（R14）。
  ///
  /// 返回：void。
  Future<void> _pickRoutePair() async {
    final result = await context.push<RoutePair>(
      AppRoutes.routePairPicker,
      extra: _form.routePair,
    );
    if (result == null || !mounted) return;
    _updateForm(_form.withRoutePair(result));
  }

  @override
  Widget build(BuildContext context) {
    // [124] B3：watch 服务端模板，数据到达后回写表单。不用 ref.listen ——
    // WidgetRef.listen 无 fireImmediately，family 缓存命中（再次进入发布页
    // 选同一叶子）时 provider 已是 data、不再有「下一次变化」，loadedTemplate
    // 会永远等不到。watch 在每次 build 核对一次：有数据且未回写则帧后
    // setState（build 中不可 setState）；已回写（同一实例）不再调度。
    final leafId = _form.leafCategoryId;
    if (leafId != null) {
      ref
          .watch(publishTemplateProvider(leafId))
          .whenData((template) {
            if (_form.loadedTemplate == template) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _form.loadedTemplate != template) {
                setState(() => _form = _form.withTemplate(template));
              }
            });
          });
    }

    final template = _form.template;
    // 提交闸门（模板异步闸门优先；编辑态另跳过发布仪式闸门）——唯一真源在
    // [_effectiveBlocker]，本页不再就地拼一次（两处拼装必然漂移）。
    final blocker = _effectiveBlocker();

    return Scaffold(
      backgroundColor: const Color(AppColors.background),
      appBar: AppBar(
        toolbarHeight: 48,
        backgroundColor: const Color(AppColors.surface),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back,
            color: Color(AppColors.textPrimary),
          ),
          // 返回走 _handleExit：未提交且有内容时先问「是否保存草稿」（§8.7）。
          onPressed: _handleExit,
        ),
        title: Text(
          // 编辑态标题为「编辑」：同一张表单承载新建/重发/编辑三态，
          // 标题是用户判断「我这次到底在干什么」的唯一线索（[B2-8]）。
          _isEditing ? '编辑' : '发布',
          style: TextStyle(
            fontSize: AppTypeScale.h3.size,
            fontWeight: FontWeight.w600,
            color: const Color(AppColors.textPrimary),
          ),
        ),
        actions: [
          // §5.4.1 顶部栏右上主按钮，禁用直到必填齐全。与底部主按钮同一动作 ——
          // 长表单滚到中段时顶部按钮省一次回滚。
          TextButton(
            // precheck 进行中同样禁用（防重入，见 _precheckInFlight 注释）
            onPressed: _canSubmit && !_precheckInFlight ? _submit : null,
            child: Text(
              // 编辑态主按钮为「保存」：提交语义是更新而非新发布。
              _isEditing ? '保存' : '发布',
              style: TextStyle(
                fontSize: AppTypeScale.body.size,
                fontWeight: FontWeight.w600,
                color: _canSubmit
                    ? const Color(AppColors.primary)
                    : const Color(AppColors.textPlaceholder),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        // 底部留白避开常驻主按钮条，否则最后一段会被压住（详情页同做法）
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _KindSwitch(
            kind: _form.kind,
            onChanged: (k) => _updateForm(_form.copyWith(kind: k)),
          ),
          _SectionCard(
            index: 1,
            title: '选择分类',
            done: _form.leafCategoryId != null,
            child: _CategoryRow(
              leafId: _form.leafCategoryId,
              onTap: _pickCategory,
            ),
          ),
          _SectionCard(
            index: 2,
            title: '位置',
            done: _form.hasLocation,
            child: _LocationRow(
              hasLocation: _form.hasLocation,
              locationLabel: _form.locationLabel,
              doorNumber: _form.doorNumber,
              onUseCurrent: _useCurrentLocation,
              onPickOnMap: _pickOnMap,
            ),
          ),
          _SectionCard(
            index: 3,
            title: '标题',
            done: _form.title.trim().isNotEmpty,
            child: TextField(
              controller: _titleCtrl,
              maxLength: 40,
              decoration: _fieldDecoration(
                hint: template.titlePlaceholder,
                // 需求态的标题前缀由分类自动推导（§7.4.3），做成不可编辑前缀
                // 而非替用户改标题文本：改了他的输入，他下次编辑时会看到
                // 一个自己没打过的方括号。
                prefix: demandPrefixFor(_form.kind, _form.leafCategoryId),
              ).copyWith(counterText: ''),
              onChanged: (v) => _updateForm(_form.copyWith(title: v)),
            ),
          ),
          _SectionCard(
            index: 4,
            title: '价格',
            done: _form.priceSettled,
            child: _PriceRow(
              form: _form,
              controller: _priceCtrl,
              onPriceChanged: (v) => _updateForm(_form.copyWith(priceText: v)),
              onUnitChanged: (u) => _updateForm(_form.copyWith(priceUnit: u)),
              onNegotiableChanged: (v) =>
                  _updateForm(_form.copyWith(negotiable: v)),
            ),
          ),
          _SectionCard(
            index: 5,
            title: '描述',
            done: _form.description.trim().isNotEmpty,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _HintText(template.descriptionGuide),
                const SizedBox(height: AppSpacing.sm),
                TextField(
                  controller: _descCtrl,
                  maxLines: 5,
                  minLines: 3,
                  decoration: _fieldDecoration(hint: '填得越具体越容易被联系'),
                  onChanged: (v) => _updateForm(_form.copyWith(description: v)),
                ),
                const SizedBox(height: AppSpacing.xs),
                // 字数提示只提示不拦截（§5.4.1 写的是「建议 30-200 字」）
                _HintText(_form.descriptionHint),
              ],
            ),
          ),
          // 模板附加字段（§5.4.3「附加字段」列）。通用模板无附加字段，
          // 此段自然不出现 —— 空标题的空卡片比不显示更让人以为是加载失败。
          // [124] B3：模板加载中渲染骨架（§5.6 loading 骨架屏而非转圈），
          // 此时不渲染本地字段 —— 服务端字段集合一到就整体替换，用户
          // 在本地字段上的输入可能落进不复存在的键。
          if (_form.templatePending)
            const _SectionCard(
              index: null,
              title: '分类专属信息',
              done: false,
              child: _TemplateFieldsSkeleton(),
            )
          else if (template.extraFields.isNotEmpty)
            _SectionCard(
              index: null,
              title: '分类专属信息',
              // 分类专属字段改为选填（2026-11-01），不再参与提交闸门，
              // 段标题的完成态也不再由「必填项是否齐」推导
              done: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final field in template.extraFields)
                    _TemplateField(
                      spec: field,
                      value: _form.templateValues[field.key] ?? '',
                      controller:
                          field.type == TemplateFieldType.select ||
                                  field.type == TemplateFieldType.routePair ||
                                  field.type == TemplateFieldType.datetime ||
                                  field.key == kPlateFieldKey
                              ? null
                              : _templateCtrl(field.key),
                      routePair: _form.routePair,
                      onPickRoute: _pickRoutePair,
                      onChanged: (v) => _setTemplateValue(field.key, v),
                    ),
                ],
              ),
            ),
          _SectionCard(
            index: 6,
            title: '媒体',
            done: _form.imageCount > 0,
            child: MediaSection(
              initialMedia: widget.args.initialMedia,
              onChanged: (ids) => _updateForm(_form.copyWith(mediaIds: ids)),
            ),
          ),
          _SectionCard(
            index: 7,
            title: '有效期',
            done: true,
            // §5.11（2026-11-08 口径）：默认 7 天 / 常驻二选一。
            // 编辑态同样可改（2026-11-08 二次口径）：服务端按目标与现值差异改写到期日。
            child: _ValiditySelector(
              permanent: _form.permanent,
              onChanged: (permanent) =>
                  _updateForm(_form.copyWith(permanent: permanent)),
            ),
          ),
          _SectionCard(
            index: 8,
            title: '联系方式',
            done: _form.contact.trim().isNotEmpty,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _contactCtrl,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 11,
                  decoration: _fieldDecoration(
                    hint: '请输入可联系到你的手机号',
                  ).copyWith(
                    counterText: '',
                    // 只在「已输入内容但不合法」时标红：空值不红，
                    // 否则一进页面整段就是红的
                    errorText:
                        _form.contact.trim().isNotEmpty && !_form.contactValid
                            ? PublishBlocker.invalidContact.message
                            : null,
                  ),
                  onChanged: _onContactChanged,
                ),
                const SizedBox(height: AppSpacing.sm),
                // R19（2026-11-01 口径变更）：填了手机号即默认打开，
                // 对方需先申请、你同意后才看得到号码；用户仍可手动关闭。
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '查看联系方式需申请',
                            style: TextStyle(
                              fontSize: AppTypeScale.body.size,
                              color: Color(AppColors.textPrimary),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '开启后，对方需先申请并得到你同意，才能看到手机号',
                            style: TextStyle(
                              fontSize: AppTypeScale.caption.size,
                              color: Color(AppColors.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: _form.contactApplyRequired,
                      onChanged: (v) {
                        // 记下「用户亲手拨过」：此后不再按号码是否非空自动改值
                        _applySwitchTouched = true;
                        _updateForm(
                          _form.copyWith(contactApplyRequired: v),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          // 资质栏（2026-10-29 并入窗口末尾、支持多选）：可选、不阻断，
          // 新建与编辑共用同一入口，取消勾选即取消挂载。
          // 未登录不渲染：`GET /cert/status` 需登录，游客态只会显示一条授权错误。
          if (ref.watch(isLoggedInProvider))
            _SectionCard(
              index: null,
              title: '资质',
              done: true,
              child: CertMountSection(
                certIds: _form.certIds.toSet(),
                enabled: !_precheckInFlight,
                onChanged: (ids) => _updateForm(
                  _form.withCertIds(ids.toList(growable: false)),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: _SubmitBar(
        agreed: _form.agreed,
        blocker: blocker,
        onAgreedChanged: (v) => _updateForm(_form.copyWith(agreed: v)),
        onShowAgreement: () => unawaited(showPublishAgreement(context)),
        // null 表示提交链路进行中（precheck 网络往返），与 blocker 禁用
        // 同效但不出禁用文案 —— 期间文案继续显示「差什么」没有意义。
        onSubmit: _precheckInFlight ? null : _submit,
      ),
    );
  }
}

/// 资源 / 需求胶囊切换（§5.4.1 第二行）。
class _KindSwitch extends StatelessWidget {
  const _KindSwitch({required this.kind, required this.onChanged});

  final PublishKind kind;
  final ValueChanged<PublishKind> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(AppColors.surface),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          for (final k in PublishKind.values)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(k),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: k == kind
                        ? const Color(AppColors.primary)
                        : const Color(AppColors.background),
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // 资源实心 / 需求空心，与地图 Marker 的双向语义一致
                      //（§5.4.1「资源实心 / 需求空心图标示意」）
                      Icon(
                        k == PublishKind.supply
                            ? Icons.circle
                            : Icons.circle_outlined,
                        size: 12,
                        color: k == kind
                            ? Colors.white
                            : const Color(AppColors.textSecondary),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        k.label,
                        style: TextStyle(
                          fontSize: AppTypeScale.body.size,
                          fontWeight: k == kind
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: k == kind
                              ? Colors.white
                              : const Color(AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 有效期选择（§5.11，2026-11-08 起支持「常驻」）。
///
/// 默认 7 天、常驻需用户主动切换：默认值就是产品口径，不把常驻做成默认
/// （长期展示的资源一旦泛滥，地图与推荐池会被历史帖占满）。
class _ValiditySelector extends StatelessWidget {
  const _ValiditySelector({
    required this.permanent,
    required this.onChanged,
  });

  /// 当前是否选择常驻。
  final bool permanent;

  /// 切换回调：参数 = 是否常驻。
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _ValidityOption(
          title: '$kDefaultValidDays 天（默认）',
          description: '到期可一键刷新续 $kDefaultValidDays 天；'
              '${NfrPostLifecycle.autoArchiveDays} 天未刷新自动退出推荐池',
          selected: !permanent,
          onTap: () => onChanged(false),
        ),
        const SizedBox(height: AppSpacing.sm),
        _ValidityOption(
          title: '常驻',
          description: '永久提供，不自动下架；适合长期有效的资源或需求，可随时手动下架',
          selected: permanent,
          onTap: () => onChanged(true),
        ),
      ],
    );
  }
}

/// 单条有效期选项（整行可点，选中态用主色勾 + 描边）。
class _ValidityOption extends StatelessWidget {
  const _ValidityOption({
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  /// 选项主文案。
  final String title;

  /// 选项说明（为何选它 / 后果是什么）。
  final String description;

  /// 是否选中。
  final bool selected;

  /// 点击选择。
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: selected
              ? const Color(AppColors.primary).withValues(alpha: 0.06)
              : const Color(AppColors.background),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: selected
                ? const Color(AppColors.primary)
                : const Color(AppColors.border),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: AppTypeScale.body.size,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                      color: const Color(AppColors.textPrimary),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: AppTypeScale.caption.size,
                      color: const Color(AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 20,
              color: selected
                  ? const Color(AppColors.primary)
                  : const Color(AppColors.textPlaceholder),
            ),
          ],
        ),
      ),
    );
  }
}

/// 表单分段卡片。
///
/// 每段带序号与「已填」标记：§5.4.1 是编号八段，而八段挤在一张连续的白底上
/// 会让用户分不清自己填到第几项。已填标记用矢量勾 + 文字，不用 emoji（§1）。
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.index,
    required this.title,
    required this.done,
    required this.child,
  });

  /// 段序号。null 表示不属 §5.4.1 编号八段（如模板附加字段段）。
  final int? index;
  final String title;
  final bool done;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      color: const Color(AppColors.surface),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (index != null) ...[
                Text(
                  '$index',
                  style: TextStyle(
                    fontSize: AppTypeScale.small.size,
                    fontWeight: FontWeight.w600,
                    color: const Color(AppColors.textPlaceholder),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Text(
                title,
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  fontWeight: FontWeight.w600,
                  color: const Color(AppColors.textPrimary),
                ),
              ),
              const Spacer(),
              if (done)
                Icon(
                  Icons.check_circle,
                  size: 16,
                  color: const Color(AppColors.success),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          child,
        ],
      ),
    );
  }
}

/// 第 1 段：分类选择行，选中后回显面包屑（§5.4.1「级联 + 面包屑」）。
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.leafId, required this.onTap});

  final int? leafId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final path = leafId == null
        ? const <String>[]
        : [for (final n in categoryPathOf(leafId!)) n.name];
    final cert = leafId == null
        ? RequiredCert.none
        : requiredCertForLeaf(leafId!);

    return InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  path.isEmpty ? '请选择分类' : path.join(' > '),
                  style: TextStyle(
                    fontSize: AppTypeScale.body.size,
                    color: path.isEmpty
                        ? const Color(AppColors.textPlaceholder)
                        : const Color(AppColors.textPrimary),
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: Color(AppColors.textPlaceholder),
              ),
            ],
          ),
          // 需资质的类目在这里先说一次，用户提交时的拦截才不显得突然（§4.4）
          if (cert != RequiredCert.none) ...[
            const SizedBox(height: AppSpacing.sm),
            _HintText('该分类发布前需完成${cert.label}认证'),
          ],
        ],
      ),
    );
  }
}

/// 第 2 段：位置。
class _LocationRow extends StatelessWidget {
  const _LocationRow({
    required this.hasLocation,
    required this.locationLabel,
    required this.doorNumber,
    required this.onUseCurrent,
    required this.onPickOnMap,
  });

  final bool hasLocation;

  /// 逆地理得到的地址文案（空串 = 未取到），用于让用户核对选点是否正确。
  final String locationLabel;

  /// 已填门牌号（空串 = 未填）。非空时附带展示，让用户知道 🟢 条件二已达成。
  final String doorNumber;

  final VoidCallback onUseCurrent;

  /// 打开地图选点模态（§5.4.1 第 2 段「地图选点」）。
  final VoidCallback onPickOnMap;

  /// 拼出位置段的展示文案：地址（取不到时退回「已使用当前位置」）+ 门牌号。
  ///
  /// 参数：无。
  ///
  /// 返回：供 [Text] 直接渲染的摘要串。
  String _locationSummary() {
    final base = locationLabel.trim().isEmpty
        ? _currentLocationLabel
        : locationLabel.trim();
    final door = doorNumber.trim();
    return door.isEmpty ? base : '$base · $door';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.place_outlined,
              size: 18,
              color: hasLocation
                  ? const Color(AppColors.primary)
                  : const Color(AppColors.textPlaceholder),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                hasLocation
                    ? _locationSummary()
                    : '尚未选择位置',
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  color: hasLocation
                      ? const Color(AppColors.textPrimary)
                      : const Color(AppColors.textPlaceholder),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            OutlinedButton(
              onPressed: hasLocation ? null : onUseCurrent,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(AppColors.primary)),
                foregroundColor: const Color(AppColors.primary),
                shape: const StadiumBorder(),
              ),
              child: Text(
                '使用当前位置',
                style: TextStyle(fontSize: AppTypeScale.small.size),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton(
              // §5.4.1 明列「地图选点」：全屏模态里拖图微调，可顺手补门牌号。
              onPressed: onPickOnMap,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(AppColors.primary)),
                foregroundColor: const Color(AppColors.primary),
                shape: const StadiumBorder(),
              ),
              child: Text(
                '地图选点',
                style: TextStyle(fontSize: AppTypeScale.small.size),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        _HintText('可见范围默认 5km；可拖动地图微调到门牌号'),
      ],
    );
  }
}

/// 第 4 段：价格 + 单位 + 可议价（§5.4.1「模板决定价格单位」）。
class _PriceRow extends StatelessWidget {
  const _PriceRow({
    required this.form,
    required this.controller,
    required this.onPriceChanged,
    required this.onUnitChanged,
    required this.onNegotiableChanged,
  });

  final PublishFormState form;
  final TextEditingController controller;
  final ValueChanged<String> onPriceChanged;
  final ValueChanged<String> onUnitChanged;
  final ValueChanged<bool> onNegotiableChanged;

  @override
  Widget build(BuildContext context) {
    final units = form.template.priceUnits;
    final unit = form.priceUnit ?? units.first;
    // 选了「面议」就不需要数字（§5.8「允许选『面议』不填数字」），
    // 此时把输入框禁掉而不是留着它可填 —— 可填又不算数最让人困惑。
    final needNumber = unit != '面议';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                enabled: needNumber,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: _fieldDecoration(
                  hint: needNumber ? '请输入价格' : '面议无需填写',
                ),
                onChanged: onPriceChanged,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              decoration: BoxDecoration(
                color: const Color(AppColors.surface),
                border: Border.all(color: const Color(AppColors.border)),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: unit,
                  isDense: true,
                  items: [
                    for (final u in units)
                      DropdownMenuItem(
                        value: u,
                        child: Text(
                          u,
                          style: TextStyle(fontSize: AppTypeScale.small.size),
                        ),
                      ),
                  ],
                  onChanged: (v) => v == null ? null : onUnitChanged(v),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: form.negotiable,
                onChanged: (v) => onNegotiableChanged(v ?? false),
                activeColor: const Color(AppColors.primary),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            GestureDetector(
              onTap: () => onNegotiableChanged(!form.negotiable),
              child: Text(
                // 与「面议」不同：可议价 = 有标价但可谈。两者并存是 §5.4.1
                // 的原样（第 4 段既有单位选项也有「⬜可议价」）。
                '可议价',
                style: TextStyle(
                  fontSize: AppTypeScale.small.size,
                  color: const Color(AppColors.textSecondary),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 模板附加字段的通用渲染（§5.4.3「附加字段」列）。
class _TemplateField extends StatelessWidget {
  const _TemplateField({
    required this.spec,
    required this.value,
    required this.controller,
    required this.onChanged,
    this.routePair,
    this.onPickRoute,
  });

  final TemplateFieldSpec spec;
  final String value;

  /// 文本类字段的控制器；[TemplateFieldType.select]、
  /// [TemplateFieldType.routePair] 与 [TemplateFieldType.datetime] 传 null。
  final TextEditingController? controller;
  final ValueChanged<String> onChanged;

  /// 当前起终点值（仅 `route_pair` 字段使用，KTD1）。
  final RoutePair? routePair;

  /// 点击摘要行进入起终点选择页（仅 `route_pair` 字段使用）。
  final VoidCallback? onPickRoute;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                spec.label,
                style: TextStyle(
                  fontSize: AppTypeScale.small.size,
                  color: const Color(AppColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (spec.type == TemplateFieldType.routePair)
            _buildRouteSummary()
          else if (spec.type == TemplateFieldType.datetime)
            // 时刻字段：值行 + 快捷 chip + 内联滚轮（R1，KTD5）。
            // 历史文本值由控件按「未选」展示、原值不被改动（R7）。
            DepartTimeField(value: value, onChanged: onChanged)
          else if (spec.type == TemplateFieldType.select)
            // 选单统一走「值行 + 下拉面板」（2026-10-31 裁定）：
            // 品牌与颜色额外开放「手动输入」兜底，车型只允许七选一。
            OptionField(
              value: value,
              options: spec.options,
              allowCustom: allowsCustomOption(spec.key),
              maxLength:
                  spec.maxLength ?? customOptionMaxLength(spec.key),
              placeholder: spec.placeholder ?? '请选择',
              onChanged: onChanged,
            )
          else if (spec.key == kPlateFieldKey)
            // 车牌：省份 + 字母下拉、号码手填，存储仍是单个字符串。
            PlateField(value: value, onChanged: onChanged)
          else
            TextField(
              controller: controller,
              keyboardType: spec.type == TemplateFieldType.number
                  ? TextInputType.number
                  : TextInputType.text,
              inputFormatters: spec.type == TemplateFieldType.number
                  ? [FilteringTextInputFormatter.digitsOnly]
                  : null,
              maxLines: spec.type == TemplateFieldType.multiline ? 3 : 1,
              maxLength: spec.maxLength,
              decoration: _fieldDecoration(
                hint: spec.placeholder ?? '',
              ).copyWith(counterText: spec.maxLength == null ? '' : null),
              onChanged: onChanged,
            ),
          // 起终点与出发时间字段的示例值没有意义（控件本身就是值），不渲染。
          if (spec.memoryHint != null &&
              spec.type != TemplateFieldType.routePair &&
              spec.type != TemplateFieldType.datetime) ...[
            const SizedBox(height: AppSpacing.xs),
            // 只显示模板给的示例值，不自称「记忆带入」：真记忆需云端（见文件头）。
            _HintText('示例：${spec.memoryHint}'),
          ],
        ],
      ),
    );
  }

  /// 起终点摘要行：未选时「选择起终点」，已选时「起点名 → 终点名」，
  /// 存量文本原样展示（KTD1）。整行可点，进入选择页（R1）。
  ///
  /// 半截对象（有名称但缺坐标）不按「已选好」渲染：blocker 仍会拦下，
  /// 直接显示缺的是哪一端，避免用户点发布才知道没填完。
  ///
  /// 返回：摘要行控件。
  Widget _buildRouteSummary() {
    final pair = routePair;
    final hasLegacyText = value.trim().isNotEmpty;
    final String text;
    if (pair != null) {
      if (pair.isComplete) {
        text = routePairLabel(pair);
      } else if (pair.origin.isLocated) {
        text = '还差终点';
      } else if (pair.destination.isLocated) {
        text = '还差起点';
      } else {
        text = '选择起终点';
      }
    } else if (hasLegacyText) {
      // 存量文本形态原样展示（KTD1），不解析成对象。
      text = value.trim();
    } else {
      text = '选择起终点';
    }

    return InkWell(
      onTap: onPickRoute,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: const Color(AppColors.background),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: const Color(AppColors.border)),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.route_outlined,
              size: 18,
              color: Color(AppColors.primary),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  color: (pair?.isComplete ?? false) || hasLegacyText
                      ? const Color(AppColors.textPrimary)
                      : const Color(AppColors.textPlaceholder),
                ),
              ),
            ),
            const Icon(
              Icons.chevron_right,
              size: 18,
              color: Color(AppColors.textPlaceholder),
            ),
          ],
        ),
      ),
    );
  }
}

/// 模板字段加载中的骨架占位（[124] B3，§5.6「loading 骨架屏，首屏不转圈」）。
///
/// 两行「标签条 + 输入框条」示意字段版面，不渲染真实字段控件 —— 服务端
/// 字段集合到达后整体替换，此时可输入的控件会让值落进不复存在的键。
class _TemplateFieldsSkeleton extends StatelessWidget {
  const _TemplateFieldsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < 2; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 72,
                  height: 12,
                  color: const Color(AppColors.background),
                ),
                const SizedBox(height: AppSpacing.sm),
                Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(AppColors.background),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 第 6 段媒体已由占位转真，见 `media_section.dart`（[B2-11]）。

/// 底部主按钮条（§5.4.1 末行「同意协议并发布」+ §5.8「协议未勾选 → Disabled」）。
class _SubmitBar extends StatelessWidget {
  const _SubmitBar({
    required this.agreed,
    required this.blocker,
    required this.onAgreedChanged,
    required this.onShowAgreement,
    required this.onSubmit,
  });

  final bool agreed;

  /// 当前阻塞原因，null 表示可提交。
  final PublishBlocker? blocker;
  final ValueChanged<bool> onAgreedChanged;

  /// 打开发布协议全文（勾选前用户须能先看到自己同意了什么）。
  final VoidCallback onShowAgreement;

  /// 提交回调；null 表示提交链路进行中（precheck 防重入），按钮禁用。
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(AppColors.surface),
      padding: EdgeInsets.only(
        left: AppSpacing.lg,
        right: AppSpacing.lg,
        top: AppSpacing.md,
        bottom: AppSpacing.md + MediaQuery.of(context).padding.bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: agreed,
                  onChanged: (v) => onAgreedChanged(v ?? false),
                  activeColor: const Color(AppColors.primary),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: GestureDetector(
                  onTap: () => onAgreedChanged(!agreed),
                  child: Text(
                    '我已阅读并同意发布协议与信息真实性承诺',
                    style: TextStyle(
                      fontSize: AppTypeScale.small.size,
                      color: const Color(AppColors.textSecondary),
                    ),
                  ),
                ),
              ),
            ],
          ),
          // 协议全文入口：文案本身是「同意」，不给可查看入口等于让用户盲签
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onShowAgreement,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                '查看《发布协议》全文',
                style: TextStyle(
                  fontSize: AppTypeScale.small.size,
                  color: const Color(AppColors.primary),
                ),
              ),
            ),
          ),
          // 禁用原因写在按钮上方而不是点了才提示：灰按钮点不动，
          // 「点了才说」这条路径在禁用态根本走不到。
          if (blocker != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              blocker!.message,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: const Color(AppColors.warningText),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 48,
            child: Pressable(
              borderRadius: BorderRadius.circular(AppRadius.full),
              child: ElevatedButton(
                // blocker 存在按原禁用语义；onSubmit 为 null 是提交进行中
                onPressed: blocker == null && onSubmit != null
                    ? onSubmit
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(AppColors.primary),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(AppColors.border),
                  disabledForegroundColor:
                      const Color(AppColors.textPlaceholder),
                  elevation: 0,
                  shape: const StadiumBorder(),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.verified_user_outlined, size: 18),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      '同意协议并发布',
                      style: TextStyle(
                        fontSize: AppTypeScale.body.size,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 次要说明文字。
class _HintText extends StatelessWidget {
  const _HintText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: AppTypeScale.caption.size,
        height: AppTypeScale.caption.lineHeight,
        color: const Color(AppColors.textPlaceholder),
      ),
    );
  }
}

/// 输入框统一装饰。
///
/// 参数 [hint] 占位文案；[prefix] 不可编辑前缀（需求态标题用）。
/// 返回与登录页同风格的 [InputDecoration]，避免两页边框不一致。
InputDecoration _fieldDecoration({required String hint, String? prefix}) {
  const border = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
    borderSide: BorderSide(color: Color(AppColors.border)),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Color(AppColors.textPlaceholder)),
    prefixText: prefix,
    prefixStyle: const TextStyle(
      color: Color(AppColors.primary),
      fontWeight: FontWeight.w600,
    ),
    filled: true,
    fillColor: const Color(AppColors.surface),
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.md,
    ),
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: const OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
      borderSide: BorderSide(color: Color(AppColors.primary), width: 1.5),
    ),
  );
}
