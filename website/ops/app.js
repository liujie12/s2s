/**
 * 找丫找 · 运营治理后台（单页应用，vanilla JS，无构建链、无第三方依赖）
 * ============================================================================
 * 功能依据：docs/PRD.md §9.10.1「运营治理后台」7 页 + 4 角色最小权限 + 审计留痕 6 条。
 * 接口依据：docs/api/openapi.yaml 的 /admin/* 与后端 controller 实现（响应统一信封
 *   { code, message, data, request_id }，code === 0 为成功，data 字段为 snake_case）。
 *
 * 契约缺口 GAP-03（已知、已按实现接线，openapi 待补）：
 *   `GET /admin/certs` 与 `POST /admin/certs/{cert_id}/review` 未写入 openapi，
 *   本页依据 src/main/java/com/s2s/server/admin/cert/AdminCertController.java
 *   与 CertReviewPageResponse / CertReviewRequest 接线（实测 200 / 40001）。
 *
 * 已知后端缺口与前端降级（不改后端、不新增错误码）：
 *   [D1] 分类无 DELETE /admin/categories/{id}：以「禁用 forbidden=1」替代删除，并在提示中说明。
 *   [D2] 模板保存 AdminTemplateSaveRequest 只有 fields（版本由后端自增）：请求只发 { fields }；
 *        若返回 40001/40903，提示版本冲突并重新加载最新版本。
 *   [D3] 举报处理 AdminReportHandleRequest 只有 action：驳回/下架理由仅前端强制校验，
 *        不随请求提交（后端无该字段承载，不落库）。
 *   [D4] 待跟进 AdminFollowUpHandleRequest 只有 remark（无 action）：请求只发 { remark }。
 *
 * 安全：所有后端字符串一律经 textContent / setAttribute 写入，禁止 innerHTML 拼接，避免 XSS。
 */
'use strict';

/* ========================================================================== *
 * 1. 常量（集中定义，禁止在业务代码里写死阈值/分页/上限）
 * ========================================================================== */

const CONFIG = Object.freeze({
  /** 后端基地址；同源部署留空。跨域调试可在 index.html 的 app.js 之前设置 window.S2S_ADMIN_API_BASE。 */
  apiBase: typeof window.S2S_ADMIN_API_BASE === 'string' ? window.S2S_ADMIN_API_BASE : '',
  /** 页码默认值 */
  pageDefault: 1,
  /** 每页条数默认值（对应 NfrAdmin.PAGE_SIZE_DEFAULT） */
  pageSizeDefault: 20,
  /** 每页条数上限（对应 NfrAdmin.PAGE_SIZE_MAX） */
  pageSizeMax: 100,
  /** 批量处理上限（对应 NfrAdmin.BATCH_MAX） */
  batchMax: 100,
  /** 审计导出上限（对应 NfrAdmin.AUDIT_EXPORT_MAX_ROWS；仅用于提示，服务端为准） */
  auditExportMaxRows: 10000,
  /** 风险分标红阈值（PRD §9.10.1 ④） */
  riskScoreThreshold: 60,
  /** 三项权重之和校验容差 */
  weightSumTolerance: 0.001,
  /** Toast 展示时长（毫秒） */
  toastDuration: 3200,
  /** 会话存储键 */
  storageKeyToken: 's2s_admin_token',
  storageKeyRole: 's2s_admin_role',
});

/** 后端错误码 → 中文提示（仅复用 PRD §12.5 已有码，禁止新增） */
const ERROR_TEXT = Object.freeze({
  40001: '参数或状态非法（例如该工单已处理）',
  40101: '未登录或登录已过期，请重新登录',
  40305: '无权限执行此操作',
  40903: '数据版本冲突，请重新加载后再试',
  41001: '资源已下架或不存在',
  50001: '服务异常，请稍后重试',
  network: '网络异常，请检查连接后重试',
  unauthorized: '无权限执行此操作',
});

/** 角色 dbValue → 中文名 */
const ROLE_LABELS = Object.freeze({
  super_admin: '超级管理员',
  auditor: '内容审核员',
  operator: '运营专员',
  algo: '算法运营',
  admin: '管理员（历史角色）',
  system: '系统',
  user: '普通用户',
});

/** 菜单与最小权限（PRD §9.10.1 权限矩阵） */
const MENU = Object.freeze([
  { route: 'categories', label: '① 分类配置', roles: ['operator', 'super_admin'] },
  { route: 'templates', label: '② 模板 Schema', roles: ['operator', 'super_admin'] },
  { route: 'match', label: '③ 撮合权重', roles: ['algo', 'super_admin'] },
  { route: 'reports', label: '④ 举报工单', roles: ['auditor', 'super_admin'] },
  { route: 'certs', label: '⑤ 认证审核', roles: ['auditor', 'super_admin'] },
  { route: 'followups', label: '⑥ 待运营跟进', roles: ['operator', 'super_admin'] },
  { route: 'switches', label: '⑦ 开关与审计', roles: ['algo', 'super_admin'] },
]);

/** 模板字段类型（对应 TemplateFieldDto.type） */
const FIELD_TYPES = Object.freeze([
  { value: 'text', label: 'text 文本' },
  { value: 'number', label: 'number 数字' },
  { value: 'select', label: 'select 单选' },
  { value: 'multi_select', label: 'multi_select 多选' },
  { value: 'date', label: 'date 日期' },
]);

const REPORT_STATUS_LABELS = Object.freeze({ pending: '待处理', handled: '已处理' });
const CERT_STATUS_LABELS = Object.freeze({ pending: '待审核', approved: '已通过', rejected: '已驳回', revoked: '已撤销' });
const FOLLOWUP_STATUS_LABELS = Object.freeze({ pending: '待跟进', handled: '已处理' });

/** 运行期状态（token 只存内存 + sessionStorage，不落 localStorage） */
const state = {
  token: '',
  role: '',
  route: '',
};

/** 各页面的筛选/分页状态（切页不丢筛选） */
const pages = {
  templates: { templateKey: '', templateVersion: 0, fields: [] },
  reports: { page: CONFIG.pageDefault, pageSize: CONFIG.pageSizeDefault, status: 'pending', reason: '' },
  certs: { page: CONFIG.pageDefault, pageSize: CONFIG.pageSizeDefault, status: 'pending' },
  followups: { page: CONFIG.pageDefault, pageSize: CONFIG.pageSizeDefault, status: 'pending' },
  switches: {
    auditPage: CONFIG.pageDefault,
    auditPageSize: CONFIG.pageSizeDefault,
    auditFilters: { operator_id: '', operator_role: '', action: '', target_type: '', target_id: '', from: '', to: '' },
  },
};

/** 举报列表当前勾选的工单 ID */
const selectedReports = new Set();

/* ========================================================================== *
 * 2. 会话
 * ========================================================================== */

/**
 * 读取本标签页会话中的后台 Token 与角色。
 * @returns {{token: string, role: string}} 会话对象；sessionStorage 不可用时返回空串
 */
function getStoredSession() {
  try {
    return {
      token: window.sessionStorage.getItem(CONFIG.storageKeyToken) || '',
      role: window.sessionStorage.getItem(CONFIG.storageKeyRole) || '',
    };
  } catch (err) {
    return { token: '', role: '' };
  }
}

/**
 * 写入会话（仅 sessionStorage，关闭标签页即失效）。
 * @param {string} token 后台 JWT
 * @param {string} role 角色 dbValue
 * @returns {void}
 */
function saveSession(token, role) {
  try {
    window.sessionStorage.setItem(CONFIG.storageKeyToken, token);
    window.sessionStorage.setItem(CONFIG.storageKeyRole, role);
  } catch (err) {
    /* 隐私模式下 sessionStorage 可能不可用：降级为内存态 */
  }
}

/**
 * 清空会话。
 * @returns {void}
 */
function clearSession() {
  try {
    window.sessionStorage.removeItem(CONFIG.storageKeyToken);
    window.sessionStorage.removeItem(CONFIG.storageKeyRole);
  } catch (err) {
    /* 同上，忽略存储不可用 */
  }
}

/* ========================================================================== *
 * 3. DOM 工具（统一走 textContent，天然防 XSS）
 * ========================================================================== */

/**
 * 递归追加子节点；字符串一律转为文本节点（不解析 HTML）。
 * @param {Node} node 目标节点
 * @param {Node|string|Array|undefined|null} children 子节点、文本或它们的数组
 * @returns {void}
 */
function appendChildren(node, children) {
  if (children === null || children === undefined) return;
  if (Array.isArray(children)) {
    children.forEach((child) => appendChildren(node, child));
    return;
  }
  if (children instanceof Node) {
    node.appendChild(children);
    return;
  }
  node.appendChild(document.createTextNode(String(children)));
}

/**
 * 创建 DOM 元素的统一入口。
 * @param {string} tag 标签名
 * @param {Object} [attrs] 属性表：class→className、text→textContent、dataset→data-*、
 *                         onXxx→事件监听、其余→setAttribute
 * @param {Node|string|Array|undefined|null} [children] 子节点
 * @returns {HTMLElement} 创建的元素
 */
function el(tag, attrs, children) {
  const node = document.createElement(tag);
  const map = attrs || {};
  Object.keys(map).forEach((key) => {
    const value = map[key];
    if (value === null || value === undefined || value === false) return;
    if (key === 'text') {
      node.textContent = String(value);
      return;
    }
    if (key === 'class') {
      node.className = String(value);
      return;
    }
    if (key === 'dataset') {
      Object.keys(value).forEach((name) => {
        node.dataset[name] = String(value[name]);
      });
      return;
    }
    if (key.slice(0, 2) === 'on' && typeof value === 'function') {
      node.addEventListener(key.slice(2).toLowerCase(), value);
      return;
    }
    if (value === true) {
      node.setAttribute(key, '');
      return;
    }
    node.setAttribute(key, String(value));
  });
  appendChildren(node, children);
  return node;
}

/**
 * 创建 <option> 元素。
 * @param {string} value 提交值
 * @param {string} label 展示文案
 * @param {boolean} selected 是否默认选中
 * @returns {HTMLOptionElement} option 元素
 */
function option(value, label, selected) {
  const node = el('option', { value: String(value), text: label });
  if (selected) node.selected = true;
  return node;
}

/**
 * 工具栏中的「标签 + 控件」内联字段。
 * @param {string} label 标签文案
 * @param {HTMLElement} control 表单控件
 * @returns {HTMLElement} label 包裹节点
 */
function inlineField(label, control) {
  return el('label', { class: 'inline-field' }, [el('span', { text: label }), control]);
}

/**
 * 设置顶栏页面标题。
 * @param {string} text 标题文案
 * @returns {void}
 */
function setPageTitle(text) {
  const node = document.getElementById('page-title');
  if (node) node.textContent = text;
}

/**
 * 构造页面头部（标题 + 描述 + 右侧操作区）。
 * @param {string} title 标题
 * @param {string} desc 描述
 * @param {Array<HTMLElement>} [actions] 右侧按钮
 * @returns {HTMLElement} 头部节点
 */
function pageHead(title, desc, actions) {
  return el('div', { class: 'page-head' }, [
    el('div', {}, [el('h2', { text: title }), el('p', { class: 'page-desc', text: desc })]),
    el('div', { class: 'page-actions' }, actions || []),
  ]);
}

/**
 * 清空内容区并返回容器。
 * @returns {HTMLElement} #content 元素
 */
function mountContent() {
  const host = document.getElementById('content');
  host.textContent = '';
  return host;
}

/**
 * 右上角 Toast 提示。
 * @param {string} message 提示文案
 * @param {string} [type] success | error | info
 * @returns {void}
 */
function toast(message, type) {
  const host = document.getElementById('toast-host');
  if (!host) return;
  const item = el('div', { class: 'toast toast-' + (type || 'info'), role: 'status', text: message });
  host.appendChild(item);
  window.setTimeout(() => {
    item.classList.add('toast-out');
    window.setTimeout(() => item.remove(), 260);
  }, CONFIG.toastDuration);
}

/**
 * 关闭当前弹窗（若存在）。
 * @returns {void}
 */
function closeModal() {
  const backdrop = document.getElementById('modal-backdrop');
  if (backdrop) backdrop.remove();
}

/**
 * 打开模态弹窗（同一时刻只保留一个）。
 * @param {{title: string, body: Node|Array, footer?: Node|Array, wide?: boolean}} options 配置
 * @returns {void}
 */
function openModal(options) {
  closeModal();
  const backdrop = el('div', { class: 'modal-backdrop', id: 'modal-backdrop' });
  const box = el('div', { class: 'modal' + (options.wide ? ' modal-wide' : ''), role: 'dialog', 'aria-modal': 'true' });
  const head = el('div', { class: 'modal-head' }, [
    el('h3', { text: options.title || '' }),
    el('button', { class: 'icon-btn', type: 'button', 'aria-label': '关闭', text: '×', onClick: closeModal }),
  ]);
  const body = el('div', { class: 'modal-body' }, options.body || []);
  box.appendChild(head);
  box.appendChild(body);
  if (options.footer) box.appendChild(el('div', { class: 'modal-foot' }, options.footer));
  backdrop.appendChild(box);
  backdrop.addEventListener('click', (event) => {
    if (event.target === backdrop) closeModal();
  });
  document.body.appendChild(backdrop);
}

/**
 * 二次确认对话框。
 * @param {string} message 确认文案
 * @returns {Promise<boolean>} 用户点击「确认」为 true
 */
function confirmDialog(message) {
  return new Promise((resolve) => {
    const confirm = el('button', {
      class: 'btn btn-primary',
      type: 'button',
      text: '确认',
      onClick: () => {
        closeModal();
        resolve(true);
      },
    });
    const cancel = el('button', {
      class: 'btn btn-ghost',
      type: 'button',
      text: '取消',
      onClick: () => {
        closeModal();
        resolve(false);
      },
    });
    openModal({
      title: '请确认',
      body: el('p', { text: message }),
      footer: [cancel, confirm],
    });
  });
}

/**
 * 格式化后端时间（Instant / ISO 字符串）。
 * @param {string|number|null|undefined} value 原始时间
 * @returns {string} yyyy-MM-dd HH:mm:ss；无法解析时原样返回；空值返回「—」
 */
function formatDateTime(value) {
  if (value === null || value === undefined || value === '') return '—';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  const pad = (num) => (num < 10 ? '0' + num : String(num));
  return (
    date.getFullYear() +
    '-' +
    pad(date.getMonth() + 1) +
    '-' +
    pad(date.getDate()) +
    ' ' +
    pad(date.getHours()) +
    ':' +
    pad(date.getMinutes()) +
    ':' +
    pad(date.getSeconds())
  );
}

/**
 * 构建标准数据表格。
 * @param {string[]} headers 表头
 * @param {Array<Array<Node|string|number|null>>} rows 行数据
 * @returns {HTMLElement} 含 table 的容器
 */
function buildTable(headers, rows) {
  const table = el('table', { class: 'table' });
  table.appendChild(el('thead', {}, el('tr', {}, headers.map((text) => el('th', { text: text })))));
  const tbody = el('tbody');
  rows.forEach((cells) => {
    tbody.appendChild(
      el(
        'tr',
        {},
        cells.map((cell) => {
          if (cell instanceof Node) return el('td', {}, cell);
          if (cell === null || cell === undefined || cell === '') return el('td', { text: '—' });
          return el('td', { text: String(cell) });
        })
      )
    );
  });
  table.appendChild(tbody);
  return el('div', { class: 'table-wrap' }, table);
}

/**
 * 生成状态徽标。
 * @param {string} text 文案
 * @param {string} [tone] ok | warn | danger | info
 * @returns {HTMLElement} 徽标节点
 */
function badge(text, tone) {
  return el('span', { class: 'badge badge-' + (tone || 'info'), text: text });
}

/**
 * 生成状态徽标（带默认 tone 规则）。
 * @param {string} value 后端状态值
 * @param {Object<string,string>} labels 值→中文映射
 * @returns {HTMLElement} 徽标节点
 */
function statusBadge(value, labels) {
  const text = labels[value] || value || '—';
  let tone = 'info';
  if (value === 'handled' || value === 'approved') tone = 'ok';
  else if (value === 'pending') tone = 'warn';
  else if (value === 'rejected' || value === 'revoked') tone = 'danger';
  return badge(text, tone);
}

/**
 * 风险分单元格（≥ 阈值标红）。
 * @param {number|null|undefined} score 风险分
 * @returns {HTMLElement} span 节点
 */
function buildRiskScore(score) {
  if (score === null || score === undefined || score === '') return el('span', { text: '—' });
  const numeric = Number(score);
  const high = Number.isFinite(numeric) && numeric >= CONFIG.riskScoreThreshold;
  return el('span', { class: high ? 'risk-high' : '', text: String(score) });
}

/**
 * 渲染分页条。
 * @param {HTMLElement} host 容器
 * @param {{page: number, total: number, pageSize: number}} meta 分页元数据
 * @param {(page: number) => void} onChange 页码切换回调
 * @returns {void}
 */
function renderPager(host, meta, onChange) {
  host.textContent = '';
  const total = Number(meta.total) || 0;
  const pageSize = Number(meta.pageSize) || CONFIG.pageSizeDefault;
  const totalPages = Math.max(1, Math.ceil(total / pageSize));
  const page = Math.min(Math.max(CONFIG.pageDefault, Number(meta.page) || CONFIG.pageDefault), totalPages);
  host.appendChild(el('span', { class: 'pager-info', text: '共 ' + total + ' 条 · 第 ' + page + '/' + totalPages + ' 页' }));
  const prev = el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '上一页', onClick: () => onChange(page - 1) });
  prev.disabled = page <= 1;
  const next = el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '下一页', onClick: () => onChange(page + 1) });
  next.disabled = page >= totalPages;
  host.appendChild(el('div', { class: 'pager-actions' }, [prev, next]));
}

/* ========================================================================== *
 * 4. 网络层
 * ========================================================================== */

/**
 * 统一的接口错误对象。
 */
class ApiError extends Error {
  /**
   * @param {number|null} code 业务码（网络异常为 null）
   * @param {string} message 后端或本地提示
   * @param {string} [requestId] 统一信封中的 request_id
   * @param {number} [httpStatus] HTTP 状态码
   */
  constructor(code, message, requestId, httpStatus) {
    super(message || '请求失败');
    this.name = 'ApiError';
    this.code = code;
    this.requestId = requestId || '';
    this.httpStatus = httpStatus || 0;
  }
}

/**
 * 将对象拼成查询串（自动跳过空值）。
 * @param {Object<string, string|number|boolean|null|undefined>} params 查询参数
 * @returns {string} 以 ? 开头的查询串；无参数时返回空串
 */
function buildQuery(params) {
  const pairs = [];
  Object.keys(params || {}).forEach((key) => {
    const value = params[key];
    if (value === null || value === undefined || value === '') return;
    pairs.push(encodeURIComponent(key) + '=' + encodeURIComponent(String(value)));
  });
  return pairs.length ? '?' + pairs.join('&') : '';
}

/**
 * 统一 API 请求：自动附带 Bearer Token、解析统一信封、按 code 抛错。
 * @param {string} path 接口路径（如 /admin/reports）
 * @param {{method?: string, body?: any, query?: Object}} [options] 请求配置
 * @returns {Promise<any>} 信封中的 data；无 data 时为 null
 * @throws {ApiError} 网络异常、响应非信封或 code !== 0
 */
async function apiFetch(path, options) {
  const opts = options || {};
  const url = CONFIG.apiBase + path + (opts.query ? buildQuery(opts.query) : '');
  const headers = { Accept: 'application/json' };
  if (opts.body !== undefined) headers['Content-Type'] = 'application/json';
  if (state.token) headers.Authorization = 'Bearer ' + state.token;

  let response;
  try {
    response = await fetch(url, {
      method: opts.method || 'GET',
      headers: headers,
      body: opts.body === undefined ? undefined : JSON.stringify(opts.body),
      credentials: 'omit',
      cache: 'no-store',
    });
  } catch (networkError) {
    throw new ApiError(null, ERROR_TEXT.network, '', 0);
  }

  let payload = null;
  try {
    payload = await response.json();
  } catch (parseError) {
    payload = null;
  }
  if (!payload || typeof payload.code !== 'number') {
    throw new ApiError(null, '服务响应格式异常（HTTP ' + response.status + '）', '', response.status);
  }
  if (payload.code !== 0) {
    throw new ApiError(payload.code, payload.message, payload.request_id, response.status);
  }
  return payload.data === undefined ? null : payload.data;
}

/**
 * 把异常翻译为中文提示（40305 统一「无权限执行此操作」，不暴露资源是否存在）。
 * @param {Error} err 异常
 * @returns {string} 中文提示
 */
function describeError(err) {
  if (err instanceof ApiError) {
    if (err.code === 40305 || err.httpStatus === 403) return ERROR_TEXT.unauthorized;
    if (err.code === 40101 || err.httpStatus === 401) return ERROR_TEXT[40101];
    if (err.code !== null && ERROR_TEXT[err.code]) return err.message || ERROR_TEXT[err.code];
    if (err.message) return err.message;
  }
  return ERROR_TEXT[50001];
}

/**
 * 统一错误处理：40101 清会话回登录页，其余 Toast 提示。
 * @param {Error} err 异常
 * @returns {void}
 */
function handleApiError(err) {
  if (err instanceof ApiError && (err.code === 40101 || err.httpStatus === 401)) {
    clearSession();
    state.token = '';
    state.role = '';
    toast(ERROR_TEXT[40101], 'error');
    showLogin();
    return;
  }
  toast(describeError(err), 'error');
}

/* ========================================================================== *
 * 5. 路由与框架
 * ========================================================================== */

/**
 * 当前角色可访问的路由列表（RBAC 菜单最小权限）。
 * @returns {string[]} 路由名数组
 */
function allowedRoutes() {
  return MENU.filter((item) => item.roles.indexOf(state.role) >= 0).map((item) => item.route);
}

/**
 * 从 location.hash 解析当前路由。
 * @returns {string} 路由名（无 hash 时为空串）
 */
function readRoute() {
  const hash = String(location.hash || '').replace(/^#\/?/, '');
  return hash.split('?')[0].replace(/\/+$/, '');
}

/**
 * 跳转到指定路由（写 hash，由 hashchange 统一渲染）。
 * @param {string} route 路由名
 * @returns {void}
 */
function navigate(route) {
  if (location.hash === '#/' + route) {
    applyRoute();
    return;
  }
  location.hash = '#/' + route;
}

/**
 * hash 变化回调：未登录时忽略。
 * @returns {void}
 */
function onHashChange() {
  if (!state.token) return;
  applyRoute();
}

/**
 * 应用当前路由：越权路由回退到第一个可访问页面。
 * @returns {void}
 */
function applyRoute() {
  const allowed = allowedRoutes();
  if (!allowed.length) {
    setPageTitle('运营治理后台');
    const host = mountContent();
    host.appendChild(
      el('div', { class: 'empty', text: '当前角色（' + (ROLE_LABELS[state.role] || state.role || '未知') + '）无可访问的功能模块' })
    );
    return;
  }
  let route = readRoute();
  if (allowed.indexOf(route) < 0) {
    route = allowed[0];
    if (location.hash !== '#/' + route) {
      location.hash = '#/' + route;
      return;
    }
  }
  state.route = route;
  setActiveNav(route);
  document.body.classList.remove('nav-open');
  renderRoute(route);
}

/**
 * 高亮当前菜单项。
 * @param {string} route 路由名
 * @returns {void}
 */
function setActiveNav(route) {
  const links = document.querySelectorAll('#nav-list a');
  Array.prototype.forEach.call(links, (link) => {
    if (link.dataset.route === route) link.classList.add('active');
    else link.classList.remove('active');
  });
}

/**
 * 分发到具体页面渲染。
 * @param {string} route 路由名
 * @returns {void}
 */
function renderRoute(route) {
  switch (route) {
    case 'categories':
      safeRender(renderCategoriesPage);
      break;
    case 'templates':
      safeRender(renderTemplatesPage);
      break;
    case 'match':
      safeRender(renderMatchPage);
      break;
    case 'reports':
      safeRender(renderReportsPage);
      break;
    case 'certs':
      safeRender(renderCertsPage);
      break;
    case 'followups':
      safeRender(renderFollowUpsPage);
      break;
    case 'switches':
      safeRender(renderSwitchesPage);
      break;
    default:
      mountContent().appendChild(el('div', { class: 'empty', text: '页面不存在' }));
  }
}

/**
 * 安全执行异步渲染函数，兜住未预料的异常。
 * @param {() => Promise<void>|void} renderer 渲染函数
 * @returns {void}
 */
function safeRender(renderer) {
  Promise.resolve()
    .then(renderer)
    .catch((err) => {
      toast(describeError(err), 'error');
    });
}

/**
 * 按角色重建侧栏菜单与角色条。
 * @returns {void}
 */
function renderChrome() {
  const chip = document.getElementById('role-chip');
  if (chip) chip.textContent = ROLE_LABELS[state.role] || state.role || '未知角色';
  const nav = document.getElementById('nav-list');
  nav.textContent = '';
  allowedRoutes().forEach((route) => {
    const meta = MENU.filter((item) => item.route === route)[0];
    nav.appendChild(el('li', {}, el('a', { href: '#/' + route, dataset: { route: route }, text: meta.label })));
  });
}

/**
 * 登录表单提交：POST /admin/login，成功后保存 token 与角色。
 * @param {Event} event 表单提交事件
 * @returns {Promise<void>}
 */
async function handleLoginSubmit(event) {
  event.preventDefault();
  const usernameInput = document.getElementById('login-username');
  const passwordInput = document.getElementById('login-password');
  const submit = document.getElementById('login-submit');
  const errorBox = document.getElementById('login-error');
  const username = usernameInput.value.trim();
  const password = passwordInput.value;
  errorBox.textContent = '';

  if (!username || !password) {
    errorBox.textContent = '请输入账号和密码';
    return;
  }

  submit.disabled = true;
  submit.textContent = '登录中…';
  try {
    const data = await apiFetch('/admin/login', { method: 'POST', body: { username: username, password: password } });
    if (!data || !data.token || !data.role) throw new ApiError(null, '登录响应异常：缺少 token 或 role');
    state.token = data.token;
    state.role = data.role;
    saveSession(data.token, data.role);
    passwordInput.value = '';
    toast('登录成功', 'success');
    showApp();
  } catch (err) {
    errorBox.textContent = describeError(err);
  } finally {
    submit.disabled = false;
    submit.textContent = '登录';
  }
}

/**
 * 显示登录视图并清空主框架。
 * @returns {void}
 */
function showLogin() {
  document.getElementById('app-view').hidden = true;
  document.getElementById('login-view').hidden = false;
  document.body.classList.remove('nav-open');
  const content = document.getElementById('content');
  if (content) content.textContent = '';
}

/**
 * 显示主框架并渲染当前路由。
 * @returns {void}
 */
function showApp() {
  document.getElementById('login-view').hidden = true;
  document.getElementById('app-view').hidden = false;
  renderChrome();
  applyRoute();
}

/**
 * 退出登录：清会话、清 hash、回登录页。
 * @returns {void}
 */
function logout() {
  clearSession();
  state.token = '';
  state.role = '';
  state.route = '';
  try {
    history.replaceState(null, '', location.pathname + location.search);
  } catch (err) {
    /* file:// 等场景下 replaceState 可能受限，忽略 */
  }
  showLogin();
  toast('已退出登录', 'info');
}

/* ========================================================================== *
 * 6. 页面 ①：分类配置
 * ========================================================================== */

/**
 * 页面 ①：分类配置（GET / POST / PUT /admin/categories）。
 * @returns {Promise<void>}
 */
async function renderCategoriesPage() {
  setPageTitle('分类配置');
  const host = mountContent();
  const card = el('div', { class: 'card' }, el('div', { class: 'loading', text: '加载中…' }));
  let items = [];
  try {
    const data = await apiFetch('/admin/categories');
    items = (data && data.items) || [];
  } catch (err) {
    card.textContent = '';
    card.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }

  host.appendChild(
    pageHead('① 分类配置', '维护类目树、图标、资质标记与禁发状态；保存后客户端 3 秒内生效。', [
      el('button', { class: 'btn btn-ghost', type: 'button', text: '刷新', onClick: () => renderCategoriesPage() }),
      el('button', { class: 'btn btn-primary', type: 'button', text: '新增叶子类目', onClick: () => openCategoryEditor(null, items) }),
    ])
  );
  host.appendChild(card);

  if (items.length) {
    card.textContent = '';
    card.appendChild(buildCategoryTable(items));
  }
}

/**
 * 构建分类树表格（按 level 缩进）。
 * @param {Array<Object>} items 类目列表
 * @returns {HTMLElement} 表格容器
 */
function buildCategoryTable(items) {
  const byId = {};
  items.forEach((item) => {
    byId[String(item.id)] = item;
  });
  const headers = ['类目名', '层级', '父类', '图标', '需资质', '状态', '排序', '聚合阈值', '操作'];
  const rows = items.map((item) => {
    const level = Number(item.level) || 1;
    const parent = item.parent_id !== null && item.parent_id !== undefined ? byId[String(item.parent_id)] : null;
    const nameCell = el('div', { class: 'tree-name lvl-' + level, text: (level > 1 ? '└ ' : '') + (item.name || '') });
    const actions = el('div', { class: 'row-actions' }, [
      el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '编辑', onClick: () => openCategoryEditor(item, items) }),
      item.forbidden === 1
        ? el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '启用', onClick: () => setCategoryForbidden(item, 0) })
        : el('button', { class: 'btn btn-ghost btn-sm btn-warn', type: 'button', text: '禁用', onClick: () => setCategoryForbidden(item, 1) }),
    ]);
    return [
      nameCell,
      'L' + level,
      parent ? parent.name : (item.parent_id === null || item.parent_id === undefined ? '—' : String(item.parent_id)),
      item.icon || '—',
      item.need_cert || '—',
      item.forbidden === 1 ? badge('已禁用', 'warn') : badge('可发布', 'ok'),
      item.sort_order === null || item.sort_order === undefined ? '—' : String(item.sort_order),
      item.cluster_threshold === null || item.cluster_threshold === undefined ? '—' : String(item.cluster_threshold),
      actions,
    ];
  });
  return buildTable(headers, rows);
}

/**
 * 切换类目禁发状态（[D1] 后端无 DELETE，用 forbidden=1 替代删除）。
 * @param {Object} item 类目条目
 * @param {number} forbidden 0=启用，1=禁用
 * @returns {Promise<void>}
 */
async function setCategoryForbidden(item, forbidden) {
  try {
    await apiFetch('/admin/categories/' + encodeURIComponent(item.id), { method: 'PUT', body: { forbidden: forbidden } });
    toast(
      forbidden === 1
        ? '已禁用该类目（后端未提供删除接口，改用禁用）'
        : '已恢复该类目，版本号已更新，客户端 3 秒内生效',
      'success'
    );
    await renderCategoriesPage();
  } catch (err) {
    handleApiError(err);
  }
}

/**
 * 打开新增/编辑类目弹窗。
 * @param {Object|null} item 编辑对象；null 表示新增
 * @param {Array<Object>} items 全量类目（用于选父类）
 * @returns {void}
 */
function openCategoryEditor(item, items) {
  const isEdit = Boolean(item);
  const nameInput = el('input', { class: 'input', type: 'text', maxlength: '32', value: isEdit ? item.name || '' : '' });
  const iconInput = el('input', { class: 'input', type: 'text', maxlength: '64', placeholder: '图标名（可空）', value: isEdit ? item.icon || '' : '' });
  const certInput = el('input', { class: 'input', type: 'text', maxlength: '32', placeholder: '如 real_name；留空=非高敏', value: isEdit ? item.need_cert || '' : '' });
  const sortInput = el('input', {
    class: 'input',
    type: 'number',
    value: isEdit && item.sort_order !== null && item.sort_order !== undefined ? String(item.sort_order) : '0',
  });
  const forbiddenInput = el('input', { type: 'checkbox', checked: isEdit && item.forbidden === 1 });
  const error = el('p', { class: 'form-error' });

  let parentControl = null;
  let parentSelect = null;
  if (isEdit) {
    const parent = items.filter((it) => String(it.id) === String(item.parent_id))[0];
    parentControl = el('input', {
      class: 'input',
      type: 'text',
      readonly: true,
      value: parent ? parent.name + '（ID ' + item.parent_id + '）' : '—',
    });
  } else {
    const l2List = items.filter((it) => Number(it.level) === 2);
    if (!l2List.length) {
      parentControl = el('div', { class: 'hint', text: '当前没有 L2 类目：后端要求 parent_id 必须指向 L2，无法新增。' });
    } else {
      parentSelect = el(
        'select',
        { class: 'input' },
        l2List.map((it) => option(String(it.id), (it.name || '') + '（ID ' + it.id + '）', false))
      );
      parentControl = parentSelect;
    }
  }

  const submit = el('button', { class: 'btn btn-primary', type: 'button', text: '保存' });
  submit.addEventListener('click', async () => {
    const name = nameInput.value.trim();
    error.textContent = '';
    if (!name) {
      error.textContent = '类目名称必填';
      return;
    }
    if (!isEdit && (!parentSelect || !parentSelect.value)) {
      error.textContent = '请选择 L2 父类目';
      return;
    }
    const payload = {
      name: name,
      icon: iconInput.value.trim(),
      need_cert: certInput.value.trim(),
      forbidden: forbiddenInput.checked ? 1 : 0,
      sort_order: Number(sortInput.value) || 0,
    };
    submit.disabled = true;
    try {
      if (isEdit) {
        await apiFetch('/admin/categories/' + encodeURIComponent(item.id), { method: 'PUT', body: payload });
      } else {
        payload.parent_id = Number(parentSelect.value);
        await apiFetch('/admin/categories', { method: 'POST', body: payload });
      }
      closeModal();
      toast('保存成功，版本号已更新，客户端 3 秒内生效', 'success');
      await renderCategoriesPage();
    } catch (err) {
      error.textContent = describeError(err);
      handleApiError(err);
    } finally {
      submit.disabled = false;
    }
  });

  openModal({
    title: isEdit ? '编辑类目 #' + item.id : '新增叶子类目',
    body: [
      el('label', { class: 'field' }, [el('span', { text: '类目名称（≤32）' }), nameInput]),
      el('label', { class: 'field' }, [el('span', { text: isEdit ? '父类目（后端不允许变更）' : '父类目（必选 L2）' }), parentControl]),
      el('label', { class: 'field' }, [el('span', { text: '图标名（≤64）' }), iconInput]),
      el('label', { class: 'field' }, [el('span', { text: '所需认证类型（≤32）' }), certInput]),
      el('label', { class: 'field' }, [el('span', { text: '排序号' }), sortInput]),
      el('label', { class: 'toggle' }, [forbiddenInput, el('span', { text: '禁发（forbidden=1）' })]),
      el('p', { class: 'hint', text: '提示：后端未提供 DELETE /admin/categories/{id}，删除以「禁用」降级实现。' }),
      error,
    ],
    footer: [submit],
  });
}

/* ========================================================================== *
 * 7. 页面 ②：模板 Schema 编辑器
 * ========================================================================== */

/**
 * 页面 ②：模板 Schema 编辑器（GET / PUT /admin/templates/{template_key}）。
 * @returns {Promise<void>}
 */
async function renderTemplatesPage() {
  setPageTitle('模板 Schema');
  const host = mountContent();
  const p = pages.templates;
  const keyInput = el('input', {
    class: 'input',
    type: 'number',
    min: '1',
    placeholder: 'L2 类目 ID',
    value: p.templateKey,
  });
  const loadBtn = el('button', {
    class: 'btn btn-primary',
    type: 'button',
    text: '加载模板',
    onClick: () => {
      p.templateKey = keyInput.value.trim();
      loadTemplate({ notify: true });
    },
  });

  host.appendChild(
    pageHead('② 模板 Schema 编辑器', 'template_key = L2 类目 ID；拖动卡片排序，右侧为保存载荷实时预览。', [
      el('button', { class: 'btn btn-ghost', type: 'button', text: '重新加载', onClick: () => loadTemplate({ notify: true }) }),
    ])
  );
  host.appendChild(el('div', { class: 'toolbar' }, [inlineField('template_key', keyInput), loadBtn]));
  host.appendChild(el('div', { id: 'template-host' }));

  if (p.templateKey) loadTemplate({ notify: false });
  else document.getElementById('template-host').appendChild(el('div', { class: 'empty', text: '请输入 L2 类目 ID 后加载模板' }));
}

/**
 * 加载模板并渲染编辑器。
 * @param {{notify?: boolean}} [options] notify=true 时提示加载结果
 * @returns {Promise<void>}
 */
async function loadTemplate(options) {
  const p = pages.templates;
  const host = document.getElementById('template-host');
  if (!host) return;
  if (!p.templateKey) {
    host.textContent = '';
    host.appendChild(el('div', { class: 'empty', text: '请输入 L2 类目 ID（template_key）后加载' }));
    return;
  }
  host.textContent = '';
  host.appendChild(el('div', { class: 'loading', text: '加载中…' }));
  try {
    const data = await apiFetch('/admin/templates/' + encodeURIComponent(p.templateKey));
    p.templateVersion = data && data.template_version !== undefined ? data.template_version : 0;
    p.fields = data && Array.isArray(data.fields) ? data.fields.map(normalizeField) : [];
    renderTemplateEditor();
    if (options && options.notify) toast('模板已加载：版本 v' + p.templateVersion, 'info');
  } catch (err) {
    host.textContent = '';
    host.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 归一化模板字段（容忍后端字段缺失 / 类型异常）。
 * @param {Object} field 原始字段
 * @returns {{key: string, label: string, type: string, required: boolean, options: string[], unit: string, placeholder: string}} 标准字段
 */
function normalizeField(field) {
  const src = field || {};
  return {
    key: typeof src.key === 'string' ? src.key : String(src.key || ''),
    label: typeof src.label === 'string' ? src.label : '',
    type: typeof src.type === 'string' ? src.type : 'text',
    required: src.required === true,
    options: Array.isArray(src.options) ? src.options.map((item) => String(item)) : [],
    unit: typeof src.unit === 'string' ? src.unit : '',
    placeholder: typeof src.placeholder === 'string' ? src.placeholder : '',
  };
}

/**
 * 渲染模板编辑器（字段卡片列表 + JSON 预览）。
 * @returns {void}
 */
function renderTemplateEditor() {
  const host = document.getElementById('template-host');
  if (!host) return;
  const p = pages.templates;
  host.textContent = '';

  const meta = el('div', { class: 'template-meta' }, [
    el('span', { class: 'tag', text: 'template_key = ' + p.templateKey }),
    el('span', { class: 'tag', text: '版本 v' + p.templateVersion }),
    el('span', { class: 'hint', text: '后端自动 version+1；若返回 40001/40903 将提示并重新加载' }),
  ]);

  const listHost = el('div', { class: 'field-list', id: 'field-list' });
  if (!p.fields.length) {
    listHost.appendChild(el('div', { class: 'empty', text: '该模板暂无字段，点击「新增字段」开始' }));
  }
  p.fields.forEach((field, index) => {
    listHost.appendChild(createFieldCard(field, index));
  });

  const addBtn = el('button', { class: 'btn btn-ghost', type: 'button', text: '+ 新增字段', onClick: addTemplateField });
  const saveBtn = el('button', { class: 'btn btn-primary', type: 'button', text: '保存模板', onClick: saveTemplate });
  const left = el('div', { class: 'template-left' }, [listHost, el('div', { class: 'template-left-foot' }, [addBtn, saveBtn])]);
  const right = el('div', { class: 'template-right' }, [
    el('div', { class: 'preview-head', text: '保存载荷预览（PUT body）' }),
    el('pre', { class: 'json-preview', id: 'template-preview' }),
  ]);

  host.appendChild(meta);
  host.appendChild(el('div', { class: 'template-grid' }, [left, right]));
  updateTemplatePreview();
}

/**
 * 构建单个字段编辑卡片（支持 HTML5 drag&drop 排序）。
 * @param {Object} field 字段对象（直接双向绑定）
 * @param {number} index 当前索引
 * @returns {HTMLElement} 卡片节点
 */
function createFieldCard(field, index) {
  const card = el('div', { class: 'field-card', draggable: 'true', dataset: { index: String(index) } });

  card.addEventListener('dragstart', (event) => {
    if (event.dataTransfer) {
      event.dataTransfer.effectAllowed = 'move';
      event.dataTransfer.setData('text/plain', String(index));
    }
    card.classList.add('dragging');
  });
  card.addEventListener('dragend', () => card.classList.remove('dragging'));
  card.addEventListener('dragover', (event) => {
    event.preventDefault();
    card.classList.add('drag-over');
  });
  card.addEventListener('dragleave', () => card.classList.remove('drag-over'));
  card.addEventListener('drop', (event) => {
    event.preventDefault();
    card.classList.remove('drag-over');
    const from = event.dataTransfer ? Number(event.dataTransfer.getData('text/plain')) : NaN;
    moveTemplateField(from, index);
  });

  const labelInput = el('input', {
    class: 'input',
    type: 'text',
    value: field.label,
    placeholder: '显示名称',
    onInput: (event) => {
      field.label = event.target.value;
      updateTemplatePreview();
    },
  });
  const typeSelect = el(
    'select',
    {
      class: 'input',
      onChange: (event) => {
        field.type = event.target.value;
        updateTemplatePreview();
      },
    },
    FIELD_TYPES.map((item) => option(item.value, item.label, item.value === field.type))
  );
  const requiredInput = el('input', {
    type: 'checkbox',
    checked: field.required === true,
    onChange: (event) => {
      field.required = event.target.checked;
      updateTemplatePreview();
    },
  });
  const placeholderInput = el('input', {
    class: 'input',
    type: 'text',
    value: field.placeholder,
    placeholder: '占位提示',
    onInput: (event) => {
      field.placeholder = event.target.value;
      updateTemplatePreview();
    },
  });
  const unitInput = el('input', {
    class: 'input',
    type: 'text',
    value: field.unit,
    placeholder: '单位（可空）',
    onInput: (event) => {
      field.unit = event.target.value;
      updateTemplatePreview();
    },
  });
  const optionsInput = el('input', {
    class: 'input',
    type: 'text',
    value: (field.options || []).join(','),
    placeholder: '选项以英文逗号分隔（仅 select/multi_select 生效）',
    onInput: (event) => {
      field.options = event.target.value
        .split(/[,，]/)
        .map((item) => item.trim())
        .filter((item) => item.length > 0);
      updateTemplatePreview();
    },
  });

  card.appendChild(
    el('div', { class: 'field-card-head' }, [
      el('span', { class: 'drag-handle', text: '⋮⋮', 'aria-hidden': 'true' }),
      el('span', { class: 'field-key', text: field.key || '（未命名 key）' }),
      el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '↑', 'aria-label': '上移', onClick: () => moveTemplateField(index, index - 1) }),
      el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '↓', 'aria-label': '下移', onClick: () => moveTemplateField(index, index + 1) }),
      el('button', { class: 'btn btn-ghost btn-sm btn-warn', type: 'button', text: '删除', onClick: () => removeTemplateField(index) }),
    ])
  );
  card.appendChild(
    el('div', { class: 'field-card-grid' }, [
      el('label', { class: 'field' }, [el('span', { text: 'key（只读）' }), el('input', { class: 'input', type: 'text', value: field.key, readonly: true })]),
      el('label', { class: 'field' }, [el('span', { text: 'label' }), labelInput]),
      el('label', { class: 'field' }, [el('span', { text: 'type' }), typeSelect]),
      el('label', { class: 'field' }, [el('span', { text: 'placeholder' }), placeholderInput]),
      el('label', { class: 'field' }, [el('span', { text: 'unit' }), unitInput]),
      el('label', { class: 'field' }, [el('span', { text: 'options' }), optionsInput]),
      el('label', { class: 'toggle' }, [requiredInput, el('span', { text: 'required 必填' })]),
    ])
  );
  return card;
}

/**
 * 刷新右侧 JSON 预览（保存载荷）。
 * @returns {void}
 */
function updateTemplatePreview() {
  const pre = document.getElementById('template-preview');
  if (!pre) return;
  const p = pages.templates;
  const key = p.templateKey !== '' && !Number.isNaN(Number(p.templateKey)) ? Number(p.templateKey) : p.templateKey;
  pre.textContent = JSON.stringify({ template_key: key, template_version: p.templateVersion, fields: p.fields }, null, 2);
}

/**
 * 移动字段位置（drag&drop 与上下按钮共用）。
 * @param {number} from 原索引
 * @param {number} to 目标索引
 * @returns {void}
 */
function moveTemplateField(from, to) {
  const p = pages.templates;
  if (!Number.isInteger(from) || from < 0 || from >= p.fields.length) return;
  const target = Math.max(0, Math.min(to, p.fields.length - 1));
  if (target === from) return;
  const moved = p.fields.splice(from, 1)[0];
  p.fields.splice(target, 0, moved);
  renderTemplateEditor();
}

/**
 * 删除字段。
 * @param {number} index 字段索引
 * @returns {void}
 */
function removeTemplateField(index) {
  const p = pages.templates;
  if (index < 0 || index >= p.fields.length) return;
  p.fields.splice(index, 1);
  renderTemplateEditor();
}

/**
 * 新增空字段（key 自动去重）。
 * @returns {void}
 */
function addTemplateField() {
  const p = pages.templates;
  const baseKey = 'field_' + (p.fields.length + 1);
  let key = baseKey;
  let suffix = 1;
  while (p.fields.some((field) => field.key === key)) {
    key = baseKey + '_' + suffix;
    suffix += 1;
  }
  p.fields.push({ key: key, label: '', type: 'text', required: false, options: [], unit: '', placeholder: '' });
  renderTemplateEditor();
}

/**
 * 保存模板（[D2] 只发 { fields }，版本由后端自增）。
 * @returns {Promise<void>}
 */
async function saveTemplate() {
  const p = pages.templates;
  if (!p.templateKey) {
    toast('请先加载模板', 'error');
    return;
  }
  try {
    await apiFetch('/admin/templates/' + encodeURIComponent(p.templateKey), {
      method: 'PUT',
      body: { fields: p.fields.map(normalizeField) },
    });
    toast('模板已保存，版本号已更新，客户端 3 秒内生效', 'success');
    await loadTemplate({ notify: false });
  } catch (err) {
    if (err instanceof ApiError && (err.code === 40001 || err.code === 40903)) {
      toast('模板版本冲突或参数非法，已重新加载最新版本', 'error');
      await loadTemplate({ notify: false });
      return;
    }
    handleApiError(err);
  }
}

/* ========================================================================== *
 * 8. 页面 ③：撮合权重与 AB 开关
 * ========================================================================== */

/**
 * 页面 ③：撮合权重（GET / PUT /admin/match-config）。
 * @returns {Promise<void>}
 */
async function renderMatchPage() {
  setPageTitle('撮合权重');
  const host = mountContent();
  host.appendChild(pageHead('③ 撮合权重与 AB 开关', '三项权重之和必须为 1.0；GBDT override 与灰度比例 0–100。'));
  const card = el('div', { class: 'card' }, el('div', { class: 'loading', text: '加载中…' }));
  host.appendChild(card);

  let data;
  try {
    data = await apiFetch('/admin/match-config');
  } catch (err) {
    card.textContent = '';
    card.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
    return;
  }

  const sumEl = el('div', { class: 'weight-sum', id: 'weight-sum' });
  const controls = [];

  /**
   * 同步权重和提示。
   * @returns {number} 当前三项之和
   */
  const updateSum = () => {
    const sum = controls.reduce((acc, control) => acc + control.getValue(), 0);
    const ok = Math.abs(sum - 1) <= CONFIG.weightSumTolerance;
    sumEl.textContent = '当前合计：' + sum.toFixed(2) + (ok ? '（= 1.0，可保存）' : '（必须为 1.0）');
    if (ok) sumEl.classList.remove('bad');
    else sumEl.classList.add('bad');
    return sum;
  };

  const timeControl = createWeightControl('weight_time', '时间新鲜度', data.weight_time, updateSum);
  const distanceControl = createWeightControl('weight_distance', '距离权重', data.weight_distance, updateSum);
  const completenessControl = createWeightControl('weight_completeness', '完整度权重', data.weight_completeness, updateSum);
  controls.push(timeControl, distanceControl, completenessControl);

  const gbdtInput = el('input', { type: 'checkbox', checked: data.gbdt_enabled === true });
  const grayInput = el('input', {
    class: 'input num-input',
    type: 'number',
    min: '0',
    max: '100',
    step: '1',
    value: String(data.gray_ratio === null || data.gray_ratio === undefined ? 0 : data.gray_ratio),
  });
  const grayRange = el('input', {
    type: 'range',
    min: '0',
    max: '100',
    step: '1',
    value: String(data.gray_ratio === null || data.gray_ratio === undefined ? 0 : data.gray_ratio),
  });
  grayRange.addEventListener('input', () => {
    grayInput.value = grayRange.value;
  });
  grayInput.addEventListener('input', () => {
    grayRange.value = grayInput.value;
  });

  const saveBtn = el('button', { class: 'btn btn-primary', type: 'button', text: '保存配置' });
  saveBtn.addEventListener('click', async () => {
    const sum = updateSum();
    if (Math.abs(sum - 1) > CONFIG.weightSumTolerance) {
      toast('三项权重之和必须为 1.0', 'error');
      return;
    }
    const gray = Math.max(0, Math.min(100, Math.round(Number(grayInput.value) || 0)));
    saveBtn.disabled = true;
    try {
      await apiFetch('/admin/match-config', {
        method: 'PUT',
        body: {
          weight_time: timeControl.getValue(),
          weight_distance: distanceControl.getValue(),
          weight_completeness: completenessControl.getValue(),
          gbdt_enabled: gbdtInput.checked,
          gray_ratio: gray,
        },
      });
      toast('撮合配置已保存', 'success');
      await renderMatchPage();
    } catch (err) {
      handleApiError(err);
    } finally {
      saveBtn.disabled = false;
    }
  });

  card.textContent = '';
  card.appendChild(el('div', { class: 'card-head' }, [el('h3', { text: '权重配比' }), el('span', { class: 'hint', text: 'PRD §6.11 口径' })]));
  card.appendChild(
    el('div', { class: 'card-body' }, [
      timeControl.node,
      distanceControl.node,
      completenessControl.node,
      sumEl,
      el('div', { class: 'toggle-row' }, [
        el('label', { class: 'toggle' }, [gbdtInput, el('span', { text: 'GBDT override 开关（gbdt_enabled）' })]),
        el('label', { class: 'field' }, [el('span', { text: 'AB 灰度比例（0–100）' }), grayRange, grayInput]),
      ]),
    ])
  );
  card.appendChild(el('div', { class: 'card-foot' }, [saveBtn]));
  updateSum();
}

/**
 * 创建单个权重滑杆 + 数字输入联动控件。
 * @param {string} key 字段名（weight_time 等）
 * @param {string} label 展示名
 * @param {number} initial 初始值
 * @param {() => number} onInput 变更回调
 * @returns {{node: HTMLElement, getValue: () => number}} 控件节点与取值函数
 */
function createWeightControl(key, label, initial, onInput) {
  const value = initial === null || initial === undefined ? 0 : Number(initial);
  const range = el('input', { type: 'range', min: '0', max: '1', step: '0.05', value: String(value) });
  const number = el('input', { class: 'input num-input', type: 'number', min: '0', max: '1', step: '0.05', value: String(value) });
  const sync = (next) => {
    range.value = next;
    number.value = next;
    onInput();
  };
  range.addEventListener('input', () => sync(range.value));
  number.addEventListener('input', () => sync(number.value));
  return {
    node: el('div', { class: 'weight-row', dataset: { key: key } }, [
      el('span', { class: 'weight-label', text: label }),
      range,
      number,
    ]),
    getValue: () => {
      const parsed = Number(number.value);
      return Number.isFinite(parsed) ? parsed : 0;
    },
  };
}

/* ========================================================================== *
 * 9. 页面 ④：举报工单
 * ========================================================================== */

/**
 * 页面 ④：举报工单（列表 / 详情 / 会话 / 单条与批量处理）。
 * @returns {Promise<void>}
 */
async function renderReportsPage() {
  setPageTitle('举报工单');
  const host = mountContent();
  const p = pages.reports;

  const statusSelect = el(
    'select',
    {
      class: 'input',
      onChange: (event) => {
        p.status = event.target.value;
        p.page = CONFIG.pageDefault;
        loadReports();
      },
    },
    [
      option('pending', '待处理', p.status === 'pending'),
      option('handled', '已处理', p.status === 'handled'),
      option('', '全部', p.status === ''),
    ]
  );
  const reasonInput = el('input', { class: 'input', type: 'text', placeholder: '举报原因（精确匹配，可空）', value: p.reason });
  const searchBtn = el('button', {
    class: 'btn btn-primary',
    type: 'button',
    text: '查询',
    onClick: () => {
      p.reason = reasonInput.value.trim();
      p.page = CONFIG.pageDefault;
      loadReports();
    },
  });
  const refreshBtn = el('button', { class: 'btn btn-ghost', type: 'button', text: '刷新', onClick: () => loadReports() });
  const batchBtn = el('button', { class: 'btn btn-danger', type: 'button', text: '批量处理', onClick: openBatchHandle });

  host.appendChild(
    pageHead(
      '④ 举报工单',
      '风险分 ≥ ' + CONFIG.riskScoreThreshold + ' 标红；处理动作仅 offline（下架）/ false_report（虚假举报）；理由仅前端强制校验。',
      [batchBtn, refreshBtn]
    )
  );
  host.appendChild(el('div', { class: 'toolbar' }, [inlineField('状态', statusSelect), inlineField('原因', reasonInput), searchBtn]));
  host.appendChild(el('div', { class: 'card', id: 'report-list' }, el('div', { class: 'loading', text: '加载中…' })));
  host.appendChild(el('div', { class: 'pager', id: 'report-pager' }));

  await loadReports();
}

/**
 * 加载举报工单列表（GET /admin/reports）。
 * @returns {Promise<void>}
 */
async function loadReports() {
  const host = document.getElementById('report-list');
  if (!host) return;
  const p = pages.reports;
  host.textContent = '';
  host.appendChild(el('div', { class: 'loading', text: '加载中…' }));
  selectedReports.clear();
  try {
    const data = await apiFetch('/admin/reports', {
      query: { status: p.status, reason: p.reason, page: p.page, page_size: p.pageSize },
    });
    const items = (data && data.items) || [];
    host.textContent = '';
    if (!items.length) host.appendChild(el('div', { class: 'empty', text: '当前筛选条件下没有工单' }));
    else host.appendChild(buildReportTable(items));
    const pager = document.getElementById('report-pager');
    if (pager) {
      renderPager(
        pager,
        {
          page: data ? data.page : p.page,
          total: data ? data.total : 0,
          pageSize: data ? data.page_size : p.pageSize,
        },
        (next) => {
          p.page = next;
          loadReports();
        }
      );
    }
  } catch (err) {
    host.textContent = '';
    host.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 构建举报工单表格（含批量勾选、风险分标红）。
 * @param {Array<Object>} items 工单列表
 * @returns {HTMLElement} 表格容器
 */
function buildReportTable(items) {
  const table = el('table', { class: 'table' });
  const selectAll = el('input', { type: 'checkbox', 'aria-label': '全选' });
  selectAll.addEventListener('change', () => {
    const boxes = table.querySelectorAll('tbody input[type="checkbox"]');
    Array.prototype.forEach.call(boxes, (box) => {
      box.checked = selectAll.checked;
      toggleReportSelection(Number(box.value), selectAll.checked);
    });
  });

  table.appendChild(
    el('thead', {}, el('tr', {}, [
      el('th', { class: 'col-check' }, selectAll),
      el('th', { text: '工单 ID' }),
      el('th', { text: '被举报帖子' }),
      el('th', { text: '原因' }),
      el('th', { text: '风险贡献' }),
      el('th', { text: '风险分' }),
      el('th', { text: '状态' }),
      el('th', { text: '举报时间' }),
      el('th', { text: '操作' }),
    ]))
  );

  const tbody = el('tbody');
  items.forEach((item) => {
    const box = el('input', { type: 'checkbox', value: String(item.report_id), 'aria-label': '选择工单 ' + item.report_id });
    box.addEventListener('change', () => toggleReportSelection(Number(item.report_id), box.checked));
    const handled = item.status === 'handled';
    const actions = el('div', { class: 'row-actions' }, [
      el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '详情', onClick: () => openReportDetail(item.report_id) }),
      el('button', {
        class: 'btn btn-ghost btn-sm',
        type: 'button',
        text: '处理',
        onClick: () => openReportHandle(item),
      }),
    ]);
    if (handled) actions.lastChild.disabled = true;

    tbody.appendChild(
      el('tr', {}, [
        el('td', {}, box),
        el('td', { text: String(item.report_id) }),
        el('td', { class: 'wrap', text: item.post_title || '—' }),
        el('td', { text: item.reason || '—' }),
        el('td', { text: item.weight === null || item.weight === undefined ? '—' : String(item.weight) }),
        el('td', {}, buildRiskScore(item.risk_score)),
        el('td', {}, statusBadge(item.status, REPORT_STATUS_LABELS)),
        el('td', { text: formatDateTime(item.created_at) }),
        el('td', {}, actions),
      ])
    );
  });
  table.appendChild(tbody);
  return el('div', { class: 'table-wrap' }, table);
}

/**
 * 维护批量勾选集。
 * @param {number} id 工单 ID
 * @param {boolean} checked 是否勾选
 * @returns {void}
 */
function toggleReportSelection(id, checked) {
  if (!Number.isFinite(id)) return;
  if (checked) selectedReports.add(id);
  else selectedReports.delete(id);
}

/**
 * 打开工单详情（含会话记录）。
 * @param {number} reportId 工单 ID
 * @returns {Promise<void>}
 */
async function openReportDetail(reportId) {
  const body = el('div', { class: 'detail' }, el('div', { class: 'loading', text: '加载中…' }));
  openModal({ title: '举报工单 #' + reportId, body: body, wide: true });
  try {
    const results = await Promise.all([
      apiFetch('/admin/reports/' + encodeURIComponent(reportId)),
      apiFetch('/admin/reports/' + encodeURIComponent(reportId) + '/conversation'),
    ]);
    const detail = results[0] || {};
    const conversation = results[1] || {};
    body.textContent = '';
    body.appendChild(
      buildDefinitionList([
        ['工单 ID', detail.report_id],
        ['被举报帖子', (detail.post_title || '—') + (detail.post_id ? '（#' + detail.post_id + '）' : '')],
        ['举报原因', detail.reason],
        ['举报描述', detail.description],
        ['证据链接', buildEvidence(detail.evidence_urls)],
        ['举报方权重', detail.weight],
        ['风险分', buildRiskScore(detail.risk_score)],
        ['状态', statusBadge(detail.status, REPORT_STATUS_LABELS)],
        ['举报时间', formatDateTime(detail.created_at)],
        ['处理时间', formatDateTime(detail.handled_at)],
        ['处理人', detail.handler_id],
      ])
    );
    body.appendChild(el('h4', { class: 'sub-title', text: '会话记录（conversation_id: ' + (conversation.conversation_id || '—') + '）' }));
    body.appendChild(buildConversation(conversation.messages));
  } catch (err) {
    body.textContent = '';
    body.appendChild(el('div', { class: 'empty', text: describeError(err) }));
  }
}

/**
 * 构建「字段名 → 值」定义列表。
 * @param {Array<Array<string, Node|string|number|null|undefined>>} pairs 键值对
 * @returns {HTMLElement} dl 节点
 */
function buildDefinitionList(pairs) {
  const dl = el('dl', { class: 'kv' });
  pairs.forEach((pair) => {
    dl.appendChild(el('dt', { text: pair[0] }));
    const value = pair[1];
    if (value instanceof Node) dl.appendChild(el('dd', {}, value));
    else {
      const text = value === null || value === undefined || value === '' ? '—' : String(value);
      dl.appendChild(el('dd', { text: text }));
    }
  });
  return dl;
}

/**
 * 构建证据链接列表（仅允许 http/https，防 javascript: 伪协议）。
 * @param {string[]} urls 证据 URL 数组
 * @returns {HTMLElement} 容器节点
 */
function buildEvidence(urls) {
  if (!Array.isArray(urls) || !urls.length) return el('span', { text: '—' });
  return el(
    'div',
    { class: 'evidence' },
    urls.map((url) => el('a', { href: safeUrl(url), target: '_blank', rel: 'noopener noreferrer', text: url }))
  );
}

/**
 * 过滤不安全 URL。
 * @param {string} value 原始 URL
 * @returns {string} 安全的 http(s) 地址；否则返回 #
 */
function safeUrl(value) {
  const text = String(value || '');
  return /^https?:\/\//i.test(text) ? text : '#';
}

/**
 * 构建会话消息列表。
 * @param {Array<Object>} messages 消息数组
 * @returns {HTMLElement} 容器节点
 */
function buildConversation(messages) {
  if (!Array.isArray(messages) || !messages.length) return el('div', { class: 'empty', text: '无会话记录' });
  const list = el('div', { class: 'conversation' });
  messages.forEach((msg) => {
    list.appendChild(
      el('div', { class: 'msg' }, [
        el('div', {
          class: 'msg-head',
          text:
            '#' +
            (msg.seq === null || msg.seq === undefined ? '—' : msg.seq) +
            ' · ' +
            (msg.sender_id === null || msg.sender_id === undefined ? '—' : msg.sender_id) +
            ' · ' +
            (msg.type || '—') +
            ' · ' +
            formatDateTime(msg.created_at),
        }),
        el('div', { class: 'msg-body', text: msg.content || '（空）' }),
      ])
    );
  });
  return list;
}

/**
 * 打开单条工单处理弹窗（[D3] 理由仅前端校验，请求只发 { action }）。
 * @param {Object} item 工单条目
 * @returns {void}
 */
function openReportHandle(item) {
  const actionSelect = el('select', { class: 'input' }, [
    option('offline', '下架帖子（offline）', true),
    option('false_report', '判定虚假举报（false_report）', false),
  ]);
  const reasonInput = el('textarea', { class: 'input', rows: '3', placeholder: '请填写处理理由（必填，仅前端校验）' });
  const error = el('p', { class: 'form-error' });
  const submit = el('button', { class: 'btn btn-primary', type: 'button', text: '提交处理' });

  submit.addEventListener('click', async () => {
    error.textContent = '';
    if (!reasonInput.value.trim()) {
      error.textContent = '处理理由必填';
      return;
    }
    submit.disabled = true;
    try {
      await apiFetch('/admin/reports/' + encodeURIComponent(item.report_id) + '/handle', {
        method: 'POST',
        body: { action: actionSelect.value },
      });
      closeModal();
      toast('工单已处理，列表已刷新', 'success');
      await loadReports();
    } catch (err) {
      if (err instanceof ApiError && err.code === 40001) {
        closeModal();
        toast('该工单已处理，列表已刷新', 'error');
        await loadReports();
        return;
      }
      error.textContent = describeError(err);
      handleApiError(err);
    } finally {
      submit.disabled = false;
    }
  });

  openModal({
    title: '处理工单 #' + item.report_id,
    body: [
      el('p', { class: 'hint', text: '帖子：' + (item.post_title || '—') + ' · 风险分：' + (item.risk_score === null || item.risk_score === undefined ? '—' : item.risk_score) }),
      el('label', { class: 'field' }, [el('span', { text: '处理动作' }), actionSelect]),
      el('label', { class: 'field' }, [el('span', { text: '处理理由（必填）' }), reasonInput]),
      el('p', { class: 'hint', text: '说明：后端 AdminReportHandleRequest 仅接收 action，理由不落库（D3）。' }),
      error,
    ],
    footer: [submit],
  });
}

/**
 * 打开批量处理弹窗（POST /admin/reports/batch-handle，整批同事务）。
 * @returns {void}
 */
function openBatchHandle() {
  const ids = Array.from(selectedReports);
  if (!ids.length) {
    toast('请先勾选工单', 'error');
    return;
  }
  if (ids.length > CONFIG.batchMax) {
    toast('单次批量处理上限为 ' + CONFIG.batchMax + ' 条', 'error');
    return;
  }
  const actionSelect = el('select', { class: 'input' }, [
    option('offline', '下架帖子（offline）', true),
    option('false_report', '判定虚假举报（false_report）', false),
  ]);
  const reasonInput = el('textarea', { class: 'input', rows: '3', placeholder: '请填写处理理由（必填，仅前端校验）' });
  const error = el('p', { class: 'form-error' });
  const submit = el('button', { class: 'btn btn-danger', type: 'button', text: '批量提交（' + ids.length + ' 条）' });

  submit.addEventListener('click', async () => {
    error.textContent = '';
    if (!reasonInput.value.trim()) {
      error.textContent = '处理理由必填';
      return;
    }
    submit.disabled = true;
    try {
      await apiFetch('/admin/reports/batch-handle', {
        method: 'POST',
        body: { report_ids: ids, action: actionSelect.value },
      });
      closeModal();
      toast('批量处理成功，列表已刷新', 'success');
      await loadReports();
    } catch (err) {
      if (err instanceof ApiError && err.code === 40001) {
        closeModal();
        toast('存在已处理工单（整批已回滚），列表已刷新', 'error');
        await loadReports();
        return;
      }
      error.textContent = describeError(err);
      handleApiError(err);
    } finally {
      submit.disabled = false;
    }
  });

  openModal({
    title: '批量处理 ' + ids.length + ' 条工单',
    body: [
      el('p', { class: 'hint', text: '工单 ID：' + ids.join(', ') }),
      el('label', { class: 'field' }, [el('span', { text: '处理动作' }), actionSelect]),
      el('label', { class: 'field' }, [el('span', { text: '处理理由（必填）' }), reasonInput]),
      el('p', { class: 'hint', text: '说明：整批同事务，任一条失败则整批回滚；理由不随请求提交（D3）。' }),
      error,
    ],
    footer: [submit],
  });
}

/* ========================================================================== *
 * 10. 页面 ⑤：认证审核队列
 * ========================================================================== */

/**
 * 页面 ⑤：认证审核（GAP-03，按 AdminCertController 接线）。
 * @returns {Promise<void>}
 */
async function renderCertsPage() {
  setPageTitle('认证审核');
  const host = mountContent();
  const p = pages.certs;
  const statusSelect = el(
    'select',
    {
      class: 'input',
      onChange: (event) => {
        p.status = event.target.value;
        p.page = CONFIG.pageDefault;
        loadCerts();
      },
    },
    [option('pending', '待审核', p.status === 'pending'), option('', '全部', p.status === '')]
  );

  host.appendChild(
    pageHead(
      '⑤ 认证审核队列',
      '按提交时间升序；单条审核 ≤ 3 步。注意：/admin/certs 未收录 openapi（GAP-03），依据 controller 接线。',
      [el('button', { class: 'btn btn-ghost', type: 'button', text: '刷新', onClick: () => loadCerts() })]
    )
  );
  host.appendChild(el('div', { class: 'toolbar' }, [inlineField('状态', statusSelect)]));
  host.appendChild(el('div', { class: 'card', id: 'cert-list' }, el('div', { class: 'loading', text: '加载中…' })));
  host.appendChild(el('div', { class: 'pager', id: 'cert-pager' }));

  await loadCerts();
}

/**
 * 加载认证审核队列（GET /admin/certs）。
 * @returns {Promise<void>}
 */
async function loadCerts() {
  const host = document.getElementById('cert-list');
  if (!host) return;
  const p = pages.certs;
  host.textContent = '';
  host.appendChild(el('div', { class: 'loading', text: '加载中…' }));
  try {
    const data = await apiFetch('/admin/certs', {
      query: { status: p.status, page: p.page, page_size: p.pageSize },
    });
    const items = (data && data.items) || [];
    host.textContent = '';
    if (!items.length) host.appendChild(el('div', { class: 'empty', text: '当前没有待审核的认证申请' }));
    else host.appendChild(buildCertTable(items));
    const pager = document.getElementById('cert-pager');
    if (pager) {
      renderPager(
        pager,
        { page: data ? data.page : p.page, total: data ? data.total : 0, pageSize: data ? data.page_size : p.pageSize },
        (next) => {
          p.page = next;
          loadCerts();
        }
      );
    }
  } catch (err) {
    host.textContent = '';
    host.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 构建认证队列表格。
 * @param {Array<Object>} items 认证条目
 * @returns {HTMLElement} 表格容器
 */
function buildCertTable(items) {
  const rows = items.map((item) => {
    const pending = item.status === 'pending';
    const actions = el('div', { class: 'row-actions' }, [
      el('button', { class: 'btn btn-primary btn-sm', type: 'button', text: '通过', onClick: () => approveCert(item) }),
      el('button', { class: 'btn btn-ghost btn-sm btn-warn', type: 'button', text: '驳回', onClick: () => openCertReject(item) }),
    ]);
    if (!pending) {
      actions.firstChild.disabled = true;
      actions.lastChild.disabled = true;
    }
    return [
      String(item.cert_id),
      String(item.user_id),
      item.cert_type || '—',
      statusBadge(item.status, CERT_STATUS_LABELS),
      formatDateTime(item.submitted_at),
      actions,
    ];
  });
  return buildTable(['认证 ID', '用户 ID', '认证类型', '状态', '提交时间', '操作'], rows);
}

/**
 * 通过认证（确认 → POST，共 1 步点击 + 1 次确认）。
 * @param {Object} item 认证条目
 * @returns {Promise<void>}
 */
async function approveCert(item) {
  const ok = await confirmDialog('确认通过认证 #' + item.cert_id + '（用户 ' + item.user_id + '）？');
  if (!ok) return;
  try {
    await apiFetch('/admin/certs/' + encodeURIComponent(item.cert_id) + '/review', {
      method: 'POST',
      body: { approved: true, reject_reason: '' },
    });
    toast('已通过认证，队列已刷新', 'success');
    await loadCerts();
  } catch (err) {
    handleApiError(err);
  }
}

/**
 * 驳回认证（理由必填，后端 40001 校验）。
 * @param {Object} item 认证条目
 * @returns {void}
 */
function openCertReject(item) {
  const reasonInput = el('textarea', { class: 'input', rows: '3', placeholder: '驳回原因（必填）' });
  const error = el('p', { class: 'form-error' });
  const submit = el('button', { class: 'btn btn-danger', type: 'button', text: '确认驳回' });

  submit.addEventListener('click', async () => {
    error.textContent = '';
    const reason = reasonInput.value.trim();
    if (!reason) {
      error.textContent = '驳回理由必填';
      return;
    }
    submit.disabled = true;
    try {
      await apiFetch('/admin/certs/' + encodeURIComponent(item.cert_id) + '/review', {
        method: 'POST',
        body: { approved: false, reject_reason: reason },
      });
      closeModal();
      toast('已驳回认证，队列已刷新', 'success');
      await loadCerts();
    } catch (err) {
      error.textContent = describeError(err);
      handleApiError(err);
    } finally {
      submit.disabled = false;
    }
  });

  openModal({
    title: '驳回认证 #' + item.cert_id,
    body: [
      el('p', { class: 'hint', text: '用户：' + item.user_id + ' · 类型：' + (item.cert_type || '—') }),
      el('label', { class: 'field' }, [el('span', { text: '驳回原因（必填）' }), reasonInput]),
      error,
    ],
    footer: [submit],
  });
}

/* ========================================================================== *
 * 11. 页面 ⑥：待运营跟进队列
 * ========================================================================== */

/**
 * 页面 ⑥：待运营跟进（GET /admin/follow-ups + POST /{id}/handle）。
 * @returns {Promise<void>}
 */
async function renderFollowUpsPage() {
  setPageTitle('待运营跟进');
  const host = mountContent();
  const p = pages.followups;
  const statusSelect = el(
    'select',
    {
      class: 'input',
      onChange: (event) => {
        p.status = event.target.value;
        p.page = CONFIG.pageDefault;
        loadFollowUps();
      },
    },
    [
      option('pending', '待跟进', p.status === 'pending'),
      option('handled', '已处理', p.status === 'handled'),
      option('', '全部', p.status === ''),
    ]
  );

  host.appendChild(
    pageHead('⑥ 待运营跟进队列', '无供给检索的运营跟进队列；处理动作固定为标记 handled，备注写入审计。', [
      el('button', { class: 'btn btn-ghost', type: 'button', text: '刷新', onClick: () => loadFollowUps() }),
    ])
  );
  host.appendChild(el('div', { class: 'toolbar' }, [inlineField('状态', statusSelect)]));
  host.appendChild(el('div', { class: 'card', id: 'followup-list' }, el('div', { class: 'loading', text: '加载中…' })));
  host.appendChild(el('div', { class: 'pager', id: 'followup-pager' }));

  await loadFollowUps();
}

/**
 * 加载跟进队列（GET /admin/follow-ups）。
 * @returns {Promise<void>}
 */
async function loadFollowUps() {
  const host = document.getElementById('followup-list');
  if (!host) return;
  const p = pages.followups;
  host.textContent = '';
  host.appendChild(el('div', { class: 'loading', text: '加载中…' }));
  try {
    const data = await apiFetch('/admin/follow-ups', {
      query: { status: p.status, page: p.page, page_size: p.pageSize },
    });
    const items = (data && data.items) || [];
    host.textContent = '';
    if (!items.length) host.appendChild(el('div', { class: 'empty', text: '当前没有待跟进条目' }));
    else host.appendChild(buildFollowUpTable(items));
    const pager = document.getElementById('followup-pager');
    if (pager) {
      renderPager(
        pager,
        { page: data ? data.page : p.page, total: data ? data.total : 0, pageSize: data ? data.page_size : p.pageSize },
        (next) => {
          p.page = next;
          loadFollowUps();
        }
      );
    }
  } catch (err) {
    host.textContent = '';
    host.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 构建跟进队列表格。
 * @param {Array<Object>} items 跟进条目
 * @returns {HTMLElement} 表格容器
 */
function buildFollowUpTable(items) {
  const rows = items.map((item) => {
    const actions = el('div', { class: 'row-actions' }, [
      el('button', { class: 'btn btn-ghost btn-sm', type: 'button', text: '标记已处理', onClick: () => openFollowUpHandle(item) }),
    ]);
    if (item.status === 'handled') actions.firstChild.disabled = true;
    return [
      String(item.id),
      item.user_id === null || item.user_id === undefined ? '游客' : String(item.user_id),
      item.keyword || '—',
      item.l2_category_id === null || item.l2_category_id === undefined ? '—' : String(item.l2_category_id),
      item.grid_id || '—',
      statusBadge(item.status, FOLLOWUP_STATUS_LABELS),
      formatDateTime(item.triggered_at),
      actions,
    ];
  });
  return buildTable(['条目 ID', '用户', '关键词', 'L2 类目', '坐标网格', '状态', '入队时间', '操作'], rows);
}

/**
 * 处理跟进条目（[D4] 请求只发 { remark }）。
 * @param {Object} item 跟进条目
 * @returns {void}
 */
function openFollowUpHandle(item) {
  const remarkInput = el('textarea', { class: 'input', rows: '3', maxlength: '255', placeholder: '处理备注（写入审计，可空，≤255）' });
  const error = el('p', { class: 'form-error' });
  const submit = el('button', { class: 'btn btn-primary', type: 'button', text: '确认处理' });

  submit.addEventListener('click', async () => {
    error.textContent = '';
    submit.disabled = true;
    try {
      await apiFetch('/admin/follow-ups/' + encodeURIComponent(item.id) + '/handle', {
        method: 'POST',
        body: { remark: remarkInput.value.trim() },
      });
      closeModal();
      toast('已标记为已处理，队列已刷新', 'success');
      await loadFollowUps();
    } catch (err) {
      error.textContent = describeError(err);
      handleApiError(err);
    } finally {
      submit.disabled = false;
    }
  });

  openModal({
    title: '处理跟进条目 #' + item.id,
    body: [
      el('p', { class: 'hint', text: '关键词：' + (item.keyword || '—') + ' · 网格：' + (item.grid_id || '—') }),
      el('label', { class: 'field' }, [el('span', { text: '处理备注' }), remarkInput]),
      el('p', { class: 'hint', text: '说明：后端无 action 字段，处理动作固定为标记 handled（D4）。' }),
      error,
    ],
    footer: [submit],
  });
}

/* ========================================================================== *
 * 12. 页面 ⑦：降级开关与审计日志
 * ========================================================================== */

/**
 * 页面 ⑦：降级开关 + 消息开关 +（仅 super_admin）审计日志。
 * @returns {Promise<void>}
 */
async function renderSwitchesPage() {
  setPageTitle('开关与审计');
  const host = mountContent();
  host.appendChild(
    pageHead('⑦ 降级开关与审计日志', '模型/性能降级与消息总开关；审计日志仅超级管理员可见，导出需二次确认并写入审计。')
  );
  const grid = el('div', { class: 'switch-grid' });
  host.appendChild(grid);
  await loadSwitches(grid);
  await loadMessageSwitch(grid);
  if (state.role === 'super_admin') renderAuditSection(host);
}

/**
 * 加载降级开关卡片（GET / PUT /admin/switches）。
 * @param {HTMLElement} host 卡片容器
 * @returns {Promise<void>}
 */
async function loadSwitches(host) {
  const card = el('div', { class: 'card' }, el('div', { class: 'loading', text: '加载中…' }));
  host.appendChild(card);
  try {
    const data = await apiFetch('/admin/switches');
    card.textContent = '';
    const modelInput = el('input', { type: 'checkbox', checked: data.model_downgrade_enabled === true });
    const perfInput = el('input', { type: 'checkbox', checked: data.perf_downgrade_enabled === true });
    const saveBtn = el('button', { class: 'btn btn-primary', type: 'button', text: '保存开关' });
    saveBtn.addEventListener('click', async () => {
      saveBtn.disabled = true;
      try {
        await apiFetch('/admin/switches', {
          method: 'PUT',
          body: {
            model_downgrade_enabled: modelInput.checked,
            perf_downgrade_enabled: perfInput.checked,
          },
        });
        toast('降级开关已更新', 'success');
        await renderSwitchesPage();
      } catch (err) {
        handleApiError(err);
      } finally {
        saveBtn.disabled = false;
      }
    });
    card.appendChild(el('div', { class: 'card-head' }, [el('h3', { text: '降级开关' }), el('span', { class: 'hint', text: 'model / perf' })]));
    card.appendChild(
      el('div', { class: 'toggle-row' }, [
        el('label', { class: 'toggle' }, [modelInput, el('span', { text: '模型降级（model_downgrade_enabled）' })]),
        el('label', { class: 'toggle' }, [perfInput, el('span', { text: '性能降级（perf_downgrade_enabled）' })]),
      ])
    );
    card.appendChild(el('div', { class: 'card-foot' }, [saveBtn]));
  } catch (err) {
    card.textContent = '';
    card.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 加载消息开关卡片（GET / PUT /admin/message-switch）。
 * @param {HTMLElement} host 卡片容器
 * @returns {Promise<void>}
 */
async function loadMessageSwitch(host) {
  const card = el('div', { class: 'card' }, el('div', { class: 'loading', text: '加载中…' }));
  host.appendChild(card);
  try {
    const data = await apiFetch('/admin/message-switch');
    card.textContent = '';
    const enabledInput = el('input', { type: 'checkbox', checked: data.enabled === true });
    const saveBtn = el('button', { class: 'btn btn-primary', type: 'button', text: '保存消息开关' });
    saveBtn.addEventListener('click', async () => {
      saveBtn.disabled = true;
      try {
        await apiFetch('/admin/message-switch', { method: 'PUT', body: { enabled: enabledInput.checked } });
        toast('消息开关已更新', 'success');
        await renderSwitchesPage();
      } catch (err) {
        handleApiError(err);
      } finally {
        saveBtn.disabled = false;
      }
    });
    card.appendChild(el('div', { class: 'card-head' }, [el('h3', { text: '消息总开关' }), el('span', { class: 'hint', text: 'message-switch' })]));
    card.appendChild(
      el('div', { class: 'toggle-row' }, [
        el('label', { class: 'toggle' }, [enabledInput, el('span', { text: '站内消息总开关（enabled）' })]),
      ])
    );
    card.appendChild(el('div', { class: 'card-foot' }, [saveBtn]));
  } catch (err) {
    card.textContent = '';
    card.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 渲染审计日志区（仅 super_admin）：筛选 + 表格 + 分页 + 导出。
 * @param {HTMLElement} parent 页面容器
 * @returns {void}
 */
function renderAuditSection(parent) {
  parent.appendChild(el('h3', { class: 'section-title', text: '审计日志（仅超级管理员）' }));
  const filters = pages.switches.auditFilters;

  const operatorInput = el('input', {
    class: 'input',
    type: 'number',
    min: '1',
    placeholder: '操作人 user_id',
    value: filters.operator_id,
    onInput: (event) => {
      filters.operator_id = event.target.value.trim();
    },
  });
  const roleSelect = el(
    'select',
    {
      class: 'input',
      onChange: (event) => {
        filters.operator_role = event.target.value;
      },
    },
    [
      option('', '全部角色', filters.operator_role === ''),
      option('super_admin', 'super_admin', filters.operator_role === 'super_admin'),
      option('auditor', 'auditor', filters.operator_role === 'auditor'),
      option('operator', 'operator', filters.operator_role === 'operator'),
      option('algo', 'algo', filters.operator_role === 'algo'),
      option('system', 'system', filters.operator_role === 'system'),
      option('user', 'user', filters.operator_role === 'user'),
    ]
  );
  const actionInput = el('input', { class: 'input', type: 'text', placeholder: '动作 action', value: filters.action, onInput: (event) => { filters.action = event.target.value.trim(); } });
  const targetTypeInput = el('input', { class: 'input', type: 'text', placeholder: '对象类型', value: filters.target_type, onInput: (event) => { filters.target_type = event.target.value.trim(); } });
  const targetIdInput = el('input', { class: 'input', type: 'number', min: '1', placeholder: '对象 ID', value: filters.target_id, onInput: (event) => { filters.target_id = event.target.value.trim(); } });
  const fromInput = el('input', { class: 'input', type: 'datetime-local', value: filters.from, onInput: (event) => { filters.from = event.target.value; } });
  const toInput = el('input', { class: 'input', type: 'datetime-local', value: filters.to, onInput: (event) => { filters.to = event.target.value; } });

  const searchBtn = el('button', {
    class: 'btn btn-primary',
    type: 'button',
    text: '查询',
    onClick: () => {
      pages.switches.auditPage = CONFIG.pageDefault;
      loadAuditLogs();
    },
  });
  const resetBtn = el('button', {
    class: 'btn btn-ghost',
    type: 'button',
    text: '重置',
    onClick: () => {
      pages.switches.auditFilters = { operator_id: '', operator_role: '', action: '', target_type: '', target_id: '', from: '', to: '' };
      pages.switches.auditPage = CONFIG.pageDefault;
      renderSwitchesPage();
    },
  });
  const exportBtn = el('button', {
    class: 'btn btn-danger',
    type: 'button',
    id: 'audit-export-btn',
    text: '导出 CSV',
    onClick: exportAuditLogs,
  });

  parent.appendChild(
    el('div', { class: 'toolbar' }, [
      inlineField('操作人', operatorInput),
      inlineField('角色', roleSelect),
      inlineField('动作', actionInput),
      inlineField('对象类型', targetTypeInput),
      inlineField('对象 ID', targetIdInput),
      inlineField('起', fromInput),
      inlineField('止', toInput),
      searchBtn,
      resetBtn,
      el('span', { class: 'spacer' }),
      exportBtn,
    ])
  );
  parent.appendChild(el('div', { class: 'card', id: 'audit-list' }, el('div', { class: 'loading', text: '加载中…' })));
  parent.appendChild(el('div', { class: 'pager', id: 'audit-pager' }));

  loadAuditLogs();
}

/**
 * 组装审计查询参数（snake_case，时间转 ISO LocalDateTime）。
 * @param {boolean} includePaging 是否附带分页
 * @returns {Object<string, string|number>} 查询参数
 */
function buildAuditQuery(includePaging) {
  const s = pages.switches;
  const f = s.auditFilters;
  const query = {
    operator_id: f.operator_id,
    operator_role: f.operator_role,
    action: f.action,
    target_type: f.target_type,
    target_id: f.target_id,
    from: normalizeDateTimeLocal(f.from),
    to: normalizeDateTimeLocal(f.to),
  };
  if (includePaging) {
    query.page = s.auditPage;
    query.page_size = s.auditPageSize;
  }
  return query;
}

/**
 * 把 datetime-local 的值补成 ISO LocalDateTime（yyyy-MM-ddTHH:mm:ss）。
 * @param {string} value 原始值
 * @returns {string} 规范化值；空值返回空串
 */
function normalizeDateTimeLocal(value) {
  if (!value) return '';
  return value.length === 16 ? value + ':00' : value;
}

/**
 * 加载审计日志（GET /admin/audit-logs）。
 * @returns {Promise<void>}
 */
async function loadAuditLogs() {
  const host = document.getElementById('audit-list');
  if (!host) return;
  const s = pages.switches;
  host.textContent = '';
  host.appendChild(el('div', { class: 'loading', text: '加载中…' }));
  try {
    const data = await apiFetch('/admin/audit-logs', { query: buildAuditQuery(true) });
    const items = (data && data.items) || [];
    host.textContent = '';
    if (!items.length) host.appendChild(el('div', { class: 'empty', text: '暂无审计记录' }));
    else host.appendChild(buildAuditTable(items));
    const pager = document.getElementById('audit-pager');
    if (pager) {
      renderPager(
        pager,
        { page: data ? data.page : s.auditPage, total: data ? data.total : 0, pageSize: data ? data.page_size : s.auditPageSize },
        (next) => {
          s.auditPage = next;
          loadAuditLogs();
        }
      );
    }
  } catch (err) {
    host.textContent = '';
    host.appendChild(el('div', { class: 'empty', text: describeError(err) }));
    handleApiError(err);
  }
}

/**
 * 构建审计日志表格。
 * @param {Array<Object>} items 审计条目
 * @returns {HTMLElement} 表格容器
 */
function buildAuditTable(items) {
  const rows = items.map((item) => [
    formatDateTime(item.created_at),
    item.operator_id === null || item.operator_id === undefined ? '—' : String(item.operator_id),
    item.operator_role || '—',
    item.action || '—',
    item.target_type || '—',
    item.target_id === null || item.target_id === undefined ? '—' : String(item.target_id),
    truncateCell(item.before_value),
    truncateCell(item.after_value),
    item.reason || '—',
  ]);
  return buildTable(['时间', '操作人', '角色', '动作', '对象类型', '对象 ID', '变更前', '变更后', '理由'], rows);
}

/**
 * 长文本单元格（截断 + title 全文）。
 * @param {string|null|undefined} value 原始文本
 * @returns {HTMLElement} span 节点
 */
function truncateCell(value) {
  if (value === null || value === undefined || value === '') return el('span', { text: '—' });
  const text = String(value);
  const limit = 80;
  const shown = text.length > limit ? text.slice(0, limit) + '…' : text;
  const node = el('span', { class: 'mono', text: shown });
  if (text.length > limit) node.setAttribute('title', text);
  return node;
}

/**
 * 导出审计 CSV：二次确认 → GET 信封内 content → Blob 下载。
 * @returns {Promise<void>}
 */
async function exportAuditLogs() {
  const confirmed = await confirmDialog('导出含敏感操作记录，确认后本次导出将写入审计日志。是否继续？');
  if (!confirmed) return;
  const button = document.getElementById('audit-export-btn');
  if (button) button.disabled = true;
  try {
    const data = await apiFetch('/admin/audit-logs/export', { query: buildAuditQuery(false) });
    if (!data || typeof data.content !== 'string') {
      toast('导出失败：响应缺少 content 字段', 'error');
      return;
    }
    const csvText = data.content.charCodeAt(0) === 0xfeff ? data.content : '\ufeff' + data.content;
    const blob = new Blob([csvText], { type: data.content_type || 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = el('a', { href: url, download: data.file_name || 'audit-logs.csv' });
    document.body.appendChild(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 0);
    toast('已导出 ' + (data.row_count === null || data.row_count === undefined ? 0 : data.row_count) + ' 行审计记录', 'success');
  } catch (err) {
    handleApiError(err);
  } finally {
    if (button) button.disabled = false;
  }
}

/* ========================================================================== *
 * 13. 启动
 * ========================================================================== */

/**
 * 绑定全局事件（登录、退出、侧栏收起、hash 路由）。
 * @returns {void}
 */
function bindEvents() {
  const loginForm = document.getElementById('login-form');
  if (loginForm) loginForm.addEventListener('submit', handleLoginSubmit);
  const logoutBtn = document.getElementById('logout-btn');
  if (logoutBtn) logoutBtn.addEventListener('click', logout);
  const navToggle = document.getElementById('nav-toggle');
  if (navToggle) {
    navToggle.addEventListener('click', () => {
      document.body.classList.toggle('nav-open');
    });
  }
  const backdrop = document.getElementById('sidebar-backdrop');
  if (backdrop) {
    backdrop.addEventListener('click', () => {
      document.body.classList.remove('nav-open');
    });
  }
  window.addEventListener('hashchange', onHashChange);
}

/**
 * 启动：恢复会话或展示登录页。
 * @returns {void}
 */
function boot() {
  bindEvents();
  const session = getStoredSession();
  if (session.token && session.role) {
    state.token = session.token;
    state.role = session.role;
    showApp();
  } else {
    showLogin();
  }
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', boot);
} else {
  boot();
}
