"""
Admin Page — Vault 管理页面（生成 QR 连接码 + 网络设置）
"""
import json as _json
import logging
import secrets
import base64

import bcrypt
from fastapi import APIRouter, Request, HTTPException, status
from fastapi.responses import HTMLResponse, JSONResponse
from pydantic import BaseModel

from hemory_vault.config import load_config, load_setup_config, save_setup_config, is_setup_complete
from hemory_vault.shared.vault_identity import get_or_create_vault_id
from hemory_vault.shared.registration import (
    collect_endpoints,
    detect_lan_ip,
    load_network_settings,
    save_network_settings,
)

logger = logging.getLogger(__name__)
router = APIRouter(tags=["Admin"])

config = load_config()


def _check_admin_auth(request: Request) -> bool:
    """验证 admin Basic Auth（兼容 cloud 和 selfhost 模式）。"""
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Basic "):
        return False
    try:
        decoded = base64.b64decode(auth[6:]).decode("utf-8")
        username, password = decoded.split(":", 1)
        if username != "admin":
            return False
    except Exception:
        return False

    if config.auth_mode == "selfhost":
        from hemory_vault.auth.admin_store import AdminStore
        store = AdminStore(config.vault_data_path)
        if not store.is_initialized():
            return False
        return store.verify_password(password) is not None
    else:
        # 优先使用 bcrypt hash（向导写入），否则回退明文比较（环境变量）
        if config.admin_password_hash:
            try:
                return bcrypt.checkpw(
                    password.encode("utf-8"),
                    config.admin_password_hash.encode("utf-8"),
                )
            except Exception:
                return False
        if not config.admin_password:
            return False
        return secrets.compare_digest(password, config.admin_password)


ADMIN_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Hemory Vault Admin</title>
<style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0a0a0a; color: #e0e0e0; display: flex; justify-content: center; align-items: center; min-height: 100vh; }
  .container { text-align: center; max-width: 480px; padding: 40px 20px; }
  h1 { font-size: 24px; margin-bottom: 8px; color: #fff; }
  .subtitle { font-size: 14px; color: #888; margin-bottom: 32px; }
  .vault-name { font-size: 18px; color: #aaa; margin-bottom: 24px; }
  #qr-container { margin: 24px auto; padding: 16px; background: #fff; border-radius: 12px; width: fit-content; }
  #qr-container img { display: block; }
  .btn { background: #2563eb; color: #fff; border: none; padding: 12px 28px; border-radius: 8px; font-size: 15px; cursor: pointer; transition: background 0.2s; margin-top: 16px; }
  .btn:hover { background: #1d4ed8; }
  .btn:disabled { background: #333; cursor: not-allowed; }
  .btn-sm { padding: 8px 20px; font-size: 13px; margin-top: 8px; }
  .btn-green { background: #16a34a; }
  .btn-green:hover { background: #15803d; }
  #countdown { font-size: 14px; color: #888; margin-top: 12px; }
  #status { font-size: 14px; color: #666; margin-top: 16px; }
  .loading { font-size: 16px; color: #888; margin-top: 24px; }
  .section { margin-top: 40px; padding-top: 24px; border-top: 1px solid #222; text-align: left; }
  .section h2 { font-size: 16px; color: #ccc; margin-bottom: 16px; text-align: center; }
  .field { margin-bottom: 14px; }
  .field label { display: block; font-size: 13px; color: #888; margin-bottom: 4px; }
  .field .value { font-size: 14px; color: #e0e0e0; font-family: 'SF Mono', Monaco, monospace; padding: 8px 12px; background: #1a1a1a; border-radius: 6px; border: 1px solid #333; }
  .field input { width: 100%; font-size: 14px; color: #e0e0e0; font-family: 'SF Mono', Monaco, monospace; padding: 8px 12px; background: #1a1a1a; border-radius: 6px; border: 1px solid #333; outline: none; }
  .field input:focus { border-color: #2563eb; }
  .field .hint { font-size: 11px; color: #666; margin-top: 4px; }
  .field .detected { font-size: 11px; color: #555; margin-top: 2px; }
  #net-status { font-size: 13px; margin-top: 12px; text-align: center; min-height: 20px; }
  .net-ok { color: #4ade80; }
  .net-err { color: #f87171; }
  .worker-card { background: #1a1a1a; border: 1px solid #333; border-radius: 8px; padding: 14px; margin-bottom: 10px; }
  .worker-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; }
  .worker-id { font-size: 13px; font-family: 'SF Mono', Monaco, monospace; color: #ccc; }
  .worker-badge { font-size: 11px; padding: 2px 8px; border-radius: 10px; font-weight: 600; }
  .badge-idle { background: #166534; color: #4ade80; }
  .badge-busy { background: #854d0e; color: #fbbf24; }
  .badge-offline { background: #7f1d1d; color: #f87171; }
  .worker-detail { font-size: 12px; color: #888; line-height: 1.8; }
  .worker-detail span { color: #bbb; }
  .stat-row { display: flex; justify-content: space-between; padding: 8px 12px; background: #1a1a1a; border-radius: 6px; margin-bottom: 6px; font-size: 14px; }
  .stat-label { color: #888; }
  .stat-value { color: #e0e0e0; font-family: 'SF Mono', Monaco, monospace; font-weight: 600; }
  .stat-processing { color: #fbbf24; }
  .stat-pending { color: #60a5fa; }
  .stat-completed { color: #4ade80; }
  .stat-failed { color: #f87171; }
  .empty-state { text-align: center; color: #555; font-size: 14px; padding: 20px 0; }
</style>
</head>
<body>
<div class="container">
  <h1>Hemory Vault</h1>
  <div class="vault-name">{{VAULT_NAME}}</div>
  <p class="subtitle">使用 Hemory App 扫码绑定</p>
  <div id="qr-container" style="display:none"><div id="qr-code"></div></div>
  <div id="countdown"></div>
  <div id="status"><span class="loading">正在生成连接码...</span></div>
  <button class="btn" id="refreshBtn" onclick="generateCode()" style="display:none">刷新连接码</button>

  <div class="section">
    <h2>网络地址</h2>
    <div class="field">
      <label>互联网地址 (Tunnel)</label>
      <div class="value" id="tunnel-url">加载中...</div>
    </div>
    <div class="field">
      <label>局域网地址 (LAN)</label>
      <input type="text" id="lan-url" placeholder="例如 http://10.17.0.178:8034" />
      <div class="detected" id="detected-lan-url"></div>
      <div class="hint">完整的局域网访问地址，包含协议和端口</div>
    </div>
    <div class="field">
      <label>端口</label>
      <div class="value" id="lan-port">{{PORT}}</div>
    </div>
    <div style="text-align:center">
      <button class="btn btn-sm btn-green" onclick="saveNetwork()">保存网络设置</button>
    </div>
    <div id="net-status"></div>
  </div>

  <div class="section">
    <h2>Worker 状态</h2>
    <div id="workers-list"><div class="empty-state">加载中...</div></div>
  </div>

  <div class="section">
    <h2>任务管理</h2>
    <div id="task-stats"><div class="empty-state">加载中...</div></div>
  </div>
</div>
<script src="https://cdn.jsdelivr.net/npm/qrcodejs@1.0.0/qrcode.min.js"></script>
<script>
const VAULT_ID = "{{VAULT_ID}}";
let timer = null;
let qrInstance = null;

async function generateCode() {
  const qrContainer = document.getElementById('qr-container');
  const countdown = document.getElementById('countdown');
  const statusEl = document.getElementById('status');
  const refreshBtn = document.getElementById('refreshBtn');
  qrContainer.style.display = 'none';
  countdown.textContent = '';
  statusEl.innerHTML = '<span class="loading">正在生成连接码...</span>';
  refreshBtn.style.display = 'none';
  if (timer) clearInterval(timer);

  try {
    const resp = await fetch('/claim/generate', {
      method: 'POST',
      credentials: 'same-origin'
    });
    if (!resp.ok) {
      const err = await resp.json().catch(() => ({}));
      throw new Error(err.detail || 'HTTP ' + resp.status);
    }
    const data = await resp.json();

    const payload = JSON.stringify({
      vault_id: VAULT_ID,
      claim_token: data.token,
      vault_name: data.vault_name
    });

    const qrEl = document.getElementById('qr-code');
    qrEl.innerHTML = '';
    qrInstance = new QRCode(qrEl, {
      text: payload,
      width: 256,
      height: 256,
      correctLevel: QRCode.CorrectLevel.M
    });
    qrContainer.style.display = 'block';

    statusEl.textContent = '';
    refreshBtn.style.display = 'inline-block';

    let remaining = data.ttl;
    countdown.textContent = '有效期：' + remaining + ' 秒';
    timer = setInterval(() => {
      remaining--;
      if (remaining <= 0) {
        clearInterval(timer);
        qrContainer.style.display = 'none';
        countdown.textContent = '';
        statusEl.textContent = '连接码已过期';
        refreshBtn.style.display = 'inline-block';
        return;
      }
      countdown.textContent = '有效期：' + remaining + ' 秒';
    }, 1000);
  } catch (e) {
    statusEl.textContent = '错误：' + e.message;
    refreshBtn.style.display = 'inline-block';
    console.error('generateCode error:', e);
  }
}

async function loadNetwork() {
  try {
    const resp = await fetch('/admin/network', { credentials: 'same-origin' });
    if (!resp.ok) return;
    const data = await resp.json();
    document.getElementById('tunnel-url').textContent = data.tunnel_url || '-';
    document.getElementById('lan-url').value = data.lan_url || '';
    if (data.detected_lan_url) {
      document.getElementById('detected-lan-url').textContent = '自动检测: ' + data.detected_lan_url;
    }
  } catch (e) {
    console.error('loadNetwork error:', e);
  }
}

async function saveNetwork() {
  const netStatus = document.getElementById('net-status');
  const lanUrl = document.getElementById('lan-url').value.trim();
  netStatus.textContent = '保存中...';
  netStatus.className = '';
  try {
    const resp = await fetch('/admin/network', {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ lan_url: lanUrl })
    });
    if (!resp.ok) {
      const err = await resp.json().catch(() => ({}));
      throw new Error(err.detail || 'HTTP ' + resp.status);
    }
    const data = await resp.json();
    netStatus.textContent = '已保存，局域网地址: ' + data.lan_url;
    netStatus.className = 'net-ok';
  } catch (e) {
    netStatus.textContent = '保存失败: ' + e.message;
    netStatus.className = 'net-err';
  }
}

window.addEventListener('DOMContentLoaded', () => {
  generateCode();
  loadNetwork();
  loadWorkers();
  loadTaskStats();
  setInterval(loadWorkers, 15000);
  setInterval(loadTaskStats, 30000);
});

function timeSince(isoStr) {
  const diff = Math.floor((Date.now() - new Date(isoStr).getTime()) / 1000);
  if (diff < 60) return diff + ' 秒前';
  if (diff < 3600) return Math.floor(diff / 60) + ' 分钟前';
  if (diff < 86400) return Math.floor(diff / 3600) + ' 小时前';
  return Math.floor(diff / 86400) + ' 天前';
}

async function loadWorkers() {
  const el = document.getElementById('workers-list');
  try {
    const resp = await fetch('/admin/workers', { credentials: 'same-origin' });
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const data = await resp.json();
    if (!data.workers || data.workers.length === 0) {
      el.innerHTML = '<div class="empty-state">暂无 Worker 连接</div>';
      return;
    }
    el.innerHTML = data.workers.map(w => {
      const badgeClass = w.status === 'idle' ? 'badge-idle' : w.status === 'busy' ? 'badge-busy' : 'badge-offline';
      const statusLabel = w.status === 'idle' ? '空闲' : w.status === 'busy' ? '忙碌' : '离线';
      const activeCnt = typeof w.active_tasks === 'number' ? w.active_tasks : (Array.isArray(w.active_tasks) ? w.active_tasks.length : 0);
      const completedCnt = w.completed_tasks || 0;
      const hb = w.last_heartbeat ? timeSince(w.last_heartbeat) : '-';
      let detail = '心跳: <span>' + hb + '</span>';
      if (activeCnt > 0) detail += ' · 处理中: <span>' + activeCnt + '</span>';
      if (completedCnt > 0) detail += ' · 已完成: <span>' + completedCnt + '</span>';
      return '<div class="worker-card">' +
        '<div class="worker-header">' +
          '<span class="worker-id">' + w.worker_id.substring(0, 16) + '</span>' +
          '<span class="worker-badge ' + badgeClass + '">' + statusLabel + '</span>' +
        '</div>' +
        '<div class="worker-detail">' + detail + '</div>' +
      '</div>';
    }).join('');
  } catch (e) {
    el.innerHTML = '<div class="empty-state">加载失败: ' + e.message + '</div>';
  }
}

const STAT_LABELS = { pending: '等待中', processing: '处理中', preprocessed: '预处理完成', completed: '已完成', failed: '失败', uploading: '上传中', unknown: '未知' };
const STAT_CLASSES = { pending: 'stat-pending', processing: 'stat-processing', preprocessed: 'stat-completed', completed: 'stat-completed', failed: 'stat-failed' };

async function loadTaskStats() {
  const el = document.getElementById('task-stats');
  try {
    const resp = await fetch('/admin/task-stats', { credentials: 'same-origin' });
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const data = await resp.json();
    const stats = data.task_stats || {};
    const keys = Object.keys(stats);
    if (keys.length === 0) {
      el.innerHTML = '<div class="empty-state">暂无任务</div>';
      return;
    }
    const order = ['processing', 'pending', 'uploading', 'preprocessed', 'completed', 'failed', 'unknown'];
    keys.sort((a, b) => { const ai = order.indexOf(a), bi = order.indexOf(b); return (ai < 0 ? 99 : ai) - (bi < 0 ? 99 : bi); });
    el.innerHTML = keys.map(k => {
      const cls = STAT_CLASSES[k] || '';
      return '<div class="stat-row"><span class="stat-label">' + (STAT_LABELS[k] || k) + '</span><span class="stat-value ' + cls + '">' + stats[k] + '</span></div>';
    }).join('');
  } catch (e) {
    el.innerHTML = '<div class="empty-state">加载失败: ' + e.message + '</div>';
  }
}
</script>
</body>
</html>"""


SETUP_WIZARD_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Hemory Vault 初始设置</title>
<style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0a0a0a; color: #e0e0e0; min-height: 100vh; display: flex; justify-content: center; padding: 40px 16px; }
  .wizard { max-width: 520px; width: 100%; }
  h1 { font-size: 28px; text-align: center; margin-bottom: 4px; color: #fff; }
  .logo-sub { text-align: center; font-size: 14px; color: #666; margin-bottom: 36px; }
  .section { background: #111; border: 1px solid #222; border-radius: 12px; padding: 24px; margin-bottom: 20px; }
  .section h2 { font-size: 15px; color: #aaa; margin-bottom: 16px; display: flex; align-items: center; gap: 8px; }
  .section h2 .badge { font-size: 11px; background: #333; color: #888; padding: 2px 8px; border-radius: 10px; }
  .field { margin-bottom: 14px; }
  .field label { display: block; font-size: 13px; color: #888; margin-bottom: 4px; }
  .field input, .field select { width: 100%; font-size: 14px; color: #e0e0e0; padding: 10px 12px; background: #1a1a1a; border-radius: 8px; border: 1px solid #333; outline: none; }
  .field input:focus, .field select:focus { border-color: #2563eb; }
  .field .hint { font-size: 11px; color: #555; margin-top: 4px; }
  .field input::placeholder { color: #444; }
  .radio-group { display: flex; gap: 12px; }
  .radio-opt { flex: 1; position: relative; }
  .radio-opt input[type="radio"] { position: absolute; opacity: 0; }
  .radio-opt label { display: block; padding: 14px; background: #1a1a1a; border: 2px solid #333; border-radius: 10px; cursor: pointer; text-align: center; transition: all 0.15s; }
  .radio-opt label .title { display: block; font-size: 14px; color: #e0e0e0; font-weight: 600; margin-bottom: 4px; }
  .radio-opt label .desc { display: block; font-size: 11px; color: #666; }
  .radio-opt input:checked + label { border-color: #2563eb; background: #111827; }
  .radio-opt input:checked + label .title { color: #60a5fa; }
  .toggle-row { display: flex; align-items: center; justify-content: space-between; padding: 8px 0; }
  .toggle-row span { font-size: 14px; color: #ccc; }
  .toggle { position: relative; width: 44px; height: 24px; }
  .toggle input { opacity: 0; width: 0; height: 0; }
  .toggle .slider { position: absolute; inset: 0; background: #333; border-radius: 12px; cursor: pointer; transition: 0.2s; }
  .toggle .slider::before { content: ''; position: absolute; width: 18px; height: 18px; left: 3px; top: 3px; background: #888; border-radius: 50%; transition: 0.2s; }
  .toggle input:checked + .slider { background: #2563eb; }
  .toggle input:checked + .slider::before { transform: translateX(20px); background: #fff; }
  .cloud-fields, .llm-fields { overflow: hidden; transition: max-height 0.3s, opacity 0.3s; }
  .btn-primary { display: block; width: 100%; padding: 14px; font-size: 16px; font-weight: 600; color: #fff; background: #2563eb; border: none; border-radius: 10px; cursor: pointer; transition: background 0.2s; margin-top: 8px; }
  .btn-primary:hover { background: #1d4ed8; }
  .btn-primary:disabled { background: #333; color: #666; cursor: not-allowed; }
  #msg { text-align: center; font-size: 14px; margin-top: 16px; min-height: 20px; }
  .err { color: #f87171; }
  .ok { color: #4ade80; }
  .info { color: #60a5fa; }
  .current-tag { font-size: 11px; color: #4ade80; background: #052e16; padding: 1px 6px; border-radius: 4px; margin-left: 8px; }
</style>
</head>
<body>
<div class="wizard">
  <h1>Hemory Vault</h1>
  <p class="logo-sub">初始设置向导</p>

  <!-- 1. 部署模式 -->
  <div class="section">
    <h2>部署模式</h2>
    <div class="radio-group">
      <div class="radio-opt">
        <input type="radio" name="auth_mode" id="mode_selfhost" value="selfhost" {{CHECKED_SELFHOST}}>
        <label for="mode_selfhost">
          <span class="title">自托管</span>
          <span class="desc">独立运行，本地认证</span>
        </label>
      </div>
      <div class="radio-opt">
        <input type="radio" name="auth_mode" id="mode_cloud" value="cloud" {{CHECKED_CLOUD}}>
        <label for="mode_cloud">
          <span class="title">云端连接</span>
          <span class="desc">通过 Router 验证</span>
        </label>
      </div>
    </div>
  </div>

  <!-- 2. 管理员密码 -->
  <div class="section">
    <h2>管理员密码</h2>
    <div class="field">
      <label>密码</label>
      <input type="password" id="admin_pw" placeholder="至少 8 位" autocomplete="new-password">
    </div>
    <div class="field">
      <label>确认密码</label>
      <input type="password" id="admin_pw2" placeholder="再次输入">
    </div>
    <div class="field hint">自托管模式用于登录认证；云端模式用于管理页面访问</div>
  </div>

  <!-- 3. Vault 名称 -->
  <div class="section">
    <h2>Vault 名称</h2>
    <div class="field">
      <input type="text" id="vault_name" value="{{VAULT_NAME}}" placeholder="Hemory Vault">
      <div class="hint">显示在 App 扫码连接时</div>
    </div>
  </div>

  <!-- 4. Router 连接 (cloud 模式) -->
  <div class="section cloud-fields" id="cloud_section">
    <h2>Router 连接 <span class="badge">云端模式</span></h2>
    <div class="field">
      <label>Router URL</label>
      <input type="text" id="router_url" value="{{ROUTER_URL}}" placeholder="https://hemory.net">
    </div>
    <div class="field">
      <label>JWKS URL</label>
      <input type="text" id="router_jwks_url" value="{{ROUTER_JWKS_URL}}" placeholder="https://hemory.net/api/v1/auth/.well-known/jwks.json">
    </div>
    <div class="field">
      <label>Service Token</label>
      <input type="text" id="router_service_token" value="{{ROUTER_SERVICE_TOKEN}}" placeholder="可选">
      <div class="hint">用于 Vault 注册和会话验证的服务间认证令牌</div>
    </div>
  </div>

  <!-- 5. 大模型配置 -->
  <div class="section">
    <h2>大模型配置 <span class="badge">可选</span></h2>
    <div class="toggle-row">
      <span>启用 AI 摘要</span>
      <label class="toggle">
        <input type="checkbox" id="llm_enabled" {{CHECKED_LLM}}>
        <span class="slider"></span>
      </label>
    </div>
    <div class="llm-fields" id="llm_section">
      <div class="field" style="margin-top:14px">
        <label>Provider</label>
        <select id="llm_provider">
          <option value="openrouter" {{SEL_OPENROUTER}}>OpenRouter</option>
          <option value="custom" {{SEL_CUSTOM}}>自定义 (OpenAI 兼容)</option>
        </select>
      </div>
      <div class="field">
        <label>API Key</label>
        <input type="password" id="llm_api_key" value="{{LLM_API_KEY}}" placeholder="sk-...">
      </div>
      <div class="field">
        <label>Base URL</label>
        <input type="text" id="llm_base_url" value="{{LLM_BASE_URL}}" placeholder="https://openrouter.ai/api/v1">
        <div class="hint">OpenRouter 可留空使用默认地址</div>
      </div>
      <div class="field">
        <label>模型</label>
        <input type="text" id="llm_model" value="{{LLM_MODEL}}" placeholder="anthropic/claude-3.5-sonnet">
      </div>
    </div>
  </div>

  <!-- 6. 代理设置 -->
  <div class="section">
    <h2>代理设置 <span class="badge">可选</span></h2>
    <div class="field">
      <label>HTTP Proxy</label>
      <input type="text" id="http_proxy" value="{{HTTP_PROXY}}" placeholder="http://127.0.0.1:7890">
    </div>
    <div class="field">
      <label>HTTPS Proxy</label>
      <input type="text" id="https_proxy" value="{{HTTPS_PROXY}}" placeholder="http://127.0.0.1:7890">
    </div>
    <div class="field hint">用于 LLM API 和 Router 通信的 HTTP 代理</div>
  </div>

  <button class="btn-primary" id="submitBtn" onclick="submitWizard()">完成设置</button>
  <div id="msg"></div>
</div>

<script>
// 显示/隐藏 cloud 和 llm 区块
function updateVisibility() {
  const isCloud = document.getElementById('mode_cloud').checked;
  const cs = document.getElementById('cloud_section');
  cs.style.maxHeight = isCloud ? '500px' : '0';
  cs.style.opacity = isCloud ? '1' : '0';
  cs.style.marginBottom = isCloud ? '20px' : '0';
  cs.style.padding = isCloud ? '24px' : '0 24px';
  cs.style.border = isCloud ? '' : '1px solid transparent';

  const llmOn = document.getElementById('llm_enabled').checked;
  const ls = document.getElementById('llm_section');
  ls.style.maxHeight = llmOn ? '400px' : '0';
  ls.style.opacity = llmOn ? '1' : '0';
}
document.querySelectorAll('input[name="auth_mode"]').forEach(r => r.addEventListener('change', updateVisibility));
document.getElementById('llm_enabled').addEventListener('change', updateVisibility);
updateVisibility();

async function submitWizard() {
  const msg = document.getElementById('msg');
  const btn = document.getElementById('submitBtn');
  const pw = document.getElementById('admin_pw').value;
  const pw2 = document.getElementById('admin_pw2').value;
  const mode = document.querySelector('input[name="auth_mode"]:checked')?.value;

  if (!mode) { msg.className = 'err'; msg.textContent = '请选择部署模式'; return; }
  if (pw.length < 8) { msg.className = 'err'; msg.textContent = '密码至少 8 位'; return; }
  if (pw !== pw2) { msg.className = 'err'; msg.textContent = '两次密码不一致'; return; }

  btn.disabled = true;
  msg.className = 'info'; msg.textContent = '保存中...';

  const body = {
    auth_mode: mode,
    admin_password: pw,
    vault_name: document.getElementById('vault_name').value.trim() || 'Hemory Vault',
  };

  if (mode === 'cloud') {
    body.router_url = document.getElementById('router_url').value.trim();
    body.router_jwks_url = document.getElementById('router_jwks_url').value.trim();
    body.router_service_token = document.getElementById('router_service_token').value.trim();
  }

  if (document.getElementById('llm_enabled').checked) {
    body.summarize_enabled = true;
    body.llm_provider = document.getElementById('llm_provider').value;
    body.llm_api_key = document.getElementById('llm_api_key').value.trim();
    body.llm_base_url = document.getElementById('llm_base_url').value.trim();
    body.llm_model = document.getElementById('llm_model').value.trim();
  } else {
    body.summarize_enabled = false;
  }

  const hp = document.getElementById('http_proxy').value.trim();
  const hsp = document.getElementById('https_proxy').value.trim();
  if (hp) body.http_proxy = hp;
  if (hsp) body.https_proxy = hsp;

  try {
    const resp = await fetch('/admin/setup-wizard', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body)
    });
    const data = await resp.json();
    if (resp.ok) {
      msg.className = 'ok';
      msg.textContent = data.restart_required
        ? '设置已保存，请重启 Vault 以应用配置'
        : '设置完成，正在跳转...';
      if (!data.restart_required) setTimeout(() => location.reload(), 1200);
    } else {
      msg.className = 'err';
      msg.textContent = (data.detail && data.detail.message) || data.detail || '保存失败';
      btn.disabled = false;
    }
  } catch (e) {
    msg.className = 'err'; msg.textContent = '网络错误: ' + e.message;
    btn.disabled = false;
  }
}
</script>
</body>
</html>"""


@router.get("/", response_class=HTMLResponse)
async def admin_page(request: Request):
    """Vault 管理页面"""
    # 未完成初始设置 → 显示向导（无需 auth）
    if not is_setup_complete(config.vault_data_path):
        return _render_setup_wizard()

    # selfhost 模式：已初始化，要求 Basic Auth
    if config.auth_mode == "selfhost":
        from hemory_vault.auth.admin_store import AdminStore
        store = AdminStore(config.vault_data_path)
        if not store.is_initialized():
            return _render_setup_wizard()
        if not _check_admin_auth(request):
            return HTMLResponse(
                status_code=401,
                content="Unauthorized",
                headers={"WWW-Authenticate": 'Basic realm="Hemory Vault Admin"'},
            )
    else:
        # cloud 模式：需要至少配置了明文密码或哈希密码
        if not config.admin_password and not config.admin_password_hash:
            return _render_setup_wizard()
        if not _check_admin_auth(request):
            return HTMLResponse(
                status_code=401,
                content="Unauthorized",
                headers={"WWW-Authenticate": 'Basic realm="Hemory Vault Admin"'},
            )

    vault_id = get_or_create_vault_id(config)

    # selfhost 模式：QR 码生成逻辑内嵌到 JS 中
    if config.auth_mode == "selfhost":
        net_settings = load_network_settings(config.vault_data_path)
        detected_ip = detect_lan_ip()
        lan_url = net_settings.get("lan_url") or (f"http://{detected_ip}:{config.port}" if detected_ip else f"http://localhost:{config.port}")
        tunnel_url = f"https://{vault_id[-12:]}.hemory.net"
        
        qr_payload = _json.dumps({
            "lan_url": lan_url,
            "tunnel_url": tunnel_url,
            "vault_name": config.vault_name,
            "mode": "selfhost",
        })
        html = (
            ADMIN_HTML
            .replace("{{VAULT_NAME}}", config.vault_name)
            .replace("{{VAULT_ID}}", vault_id)
            .replace("{{PORT}}", str(config.port))
            .replace("generateCode()", "generateSelfhostCode()")
            .replace("</script>", f"""
function generateSelfhostCode() {{
  const qrContainer = document.getElementById('qr-container');
  const statusEl = document.getElementById('status');
  const refreshBtn = document.getElementById('refreshBtn');
  const countdown = document.getElementById('countdown');
  const qrEl = document.getElementById('qr-code');
  qrEl.innerHTML = '';
  new QRCode(qrEl, {{
    text: {_json.dumps(qr_payload)},
    width: 256, height: 256,
    correctLevel: QRCode.CorrectLevel.M
  }});
  qrContainer.style.display = 'block';
  statusEl.textContent = '';
  countdown.textContent = '使用 Hemory App 扫码获取连接地址';
  refreshBtn.style.display = 'inline-block';
}}
</script>""")
        )
    else:
        html = (
            ADMIN_HTML
            .replace("{{VAULT_NAME}}", config.vault_name)
            .replace("{{VAULT_ID}}", vault_id)
            .replace("{{PORT}}", str(config.port))
        )

    return HTMLResponse(content=html)


class NetworkSaveRequest(BaseModel):
    lan_url: str = ""


@router.get("/admin/network")
async def get_network_settings(request: Request):
    """获取当前网络地址信息"""
    if not _check_admin_auth(request):
        raise HTTPException(status_code=401, detail="Unauthorized")

    vault_id = get_or_create_vault_id(config)
    tunnel_url = f"https://{vault_id[-12:]}.hemory.net"
    detected_ip = detect_lan_ip()
    detected_lan_url = f"http://{detected_ip}:{config.port}" if detected_ip else ""
    
    net_settings = load_network_settings(config.vault_data_path)
    lan_url = net_settings.get("lan_url") or detected_lan_url

    return JSONResponse({
        "tunnel_url": tunnel_url,
        "lan_url": lan_url,
        "detected_lan_url": detected_lan_url,
        "port": config.port,
    })


@router.post("/admin/network")
async def save_network_settings_api(body: NetworkSaveRequest, request: Request):
    """保存局域网地址设置"""
    if not _check_admin_auth(request):
        raise HTTPException(status_code=401, detail="Unauthorized")

    lan_url = body.lan_url.strip()
    if lan_url:
        # Basic URL format validation
        import re
        if not re.match(r"^https?://[\w\.\-]+:\d+$", lan_url):
            raise HTTPException(status_code=400, detail="无效的 URL 格式，应为 http://ip:port")

    settings = load_network_settings(config.vault_data_path)
    if lan_url:
        settings["lan_url"] = lan_url
    else:
        settings.pop("lan_url", None)
    save_network_settings(config.vault_data_path, settings)

    return JSONResponse({"ok": True, "lan_url": lan_url})


# --- Setup Wizard ---

import os as _os


def _render_setup_wizard() -> HTMLResponse:
    """渲染设置向导页面，预填当前配置（敏感字段不回显）。"""
    setup = load_setup_config(config.vault_data_path)
    mode = setup.get("auth_mode", config.auth_mode)
    # 敏感字段：已初始化后不预填，防止泄露
    already_initialized = is_setup_complete(config.vault_data_path)
    html = (
        SETUP_WIZARD_HTML
        .replace("{{VAULT_NAME}}", setup.get("vault_name", config.vault_name))
        .replace("{{CHECKED_SELFHOST}}", "checked" if mode == "selfhost" else "")
        .replace("{{CHECKED_CLOUD}}", "checked" if mode == "cloud" else "")
        .replace("{{ROUTER_URL}}", setup.get("router_url", config.router_url))
        .replace("{{ROUTER_JWKS_URL}}", setup.get("router_jwks_url", config.router_jwks_url))
        .replace("{{ROUTER_SERVICE_TOKEN}}", "" if already_initialized else setup.get("router_service_token", config.router_service_token or ""))
        .replace("{{CHECKED_LLM}}", "checked" if setup.get("summarize_enabled", config.summarize_enabled) else "")
        .replace("{{SEL_OPENROUTER}}", "selected" if (setup.get("llm_provider", config.llm_provider)) == "openrouter" else "")
        .replace("{{SEL_CUSTOM}}", "selected" if (setup.get("llm_provider", config.llm_provider)) == "custom" else "")
        .replace("{{LLM_API_KEY}}", "" if already_initialized else setup.get("llm_api_key", config.llm_api_key or ""))
        .replace("{{LLM_BASE_URL}}", setup.get("llm_base_url", config.llm_base_url or ""))
        .replace("{{LLM_MODEL}}", setup.get("llm_model", config.llm_model))
        .replace("{{HTTP_PROXY}}", setup.get("http_proxy", _os.environ.get("HTTP_PROXY", "")))
        .replace("{{HTTPS_PROXY}}", setup.get("https_proxy", _os.environ.get("HTTPS_PROXY", "")))
    )
    return HTMLResponse(content=html)


class SetupWizardRequest(BaseModel):
    auth_mode: str
    admin_password: str
    vault_name: str = "Hemory Vault"
    router_url: str = ""
    router_jwks_url: str = ""
    router_service_token: str = ""
    summarize_enabled: bool = False
    llm_provider: str = "openrouter"
    llm_api_key: str = ""
    llm_base_url: str = ""
    llm_model: str = ""
    http_proxy: str = ""
    https_proxy: str = ""


@router.post("/admin/setup-wizard")
async def setup_wizard_api(body: SetupWizardRequest, request: Request):
    """处理设置向导提交。"""
    # 已初始化 → 必须管理员鉴权才能修改配置（防接管）
    # 例外：当前运行模式为 selfhost 且 .admin.json 丢失时放行，允许恢复初始化
    # 注意：必须用 config.auth_mode（服务器实际模式），不能用 body.auth_mode（请求可控）
    if is_setup_complete(config.vault_data_path):
        skip_auth = False
        if config.auth_mode == "selfhost":
            from hemory_vault.auth.admin_store import AdminStore
            if not AdminStore(config.vault_data_path).is_initialized():
                skip_auth = True
                logger.warning("selfhost admin store missing, allowing wizard recovery")
        if not skip_auth and not _check_admin_auth(request):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="已初始化，需要管理员鉴权才能修改配置",
            )

    if body.auth_mode not in ("cloud", "selfhost"):
        raise HTTPException(status_code=400, detail="无效的部署模式")
    if len(body.admin_password) < 8:
        raise HTTPException(status_code=400, detail="密码至少 8 位")

    # 构建持久化配置（密码使用 bcrypt 哈希，不存明文）
    hashed_pw = bcrypt.hashpw(
        body.admin_password.encode("utf-8"), bcrypt.gensalt()
    ).decode("utf-8")
    setup_data: dict = {
        "auth_mode": body.auth_mode,
        "vault_name": body.vault_name or "Hemory Vault",
        "admin_password_hash": hashed_pw,
        "summarize_enabled": body.summarize_enabled,
    }

    if body.auth_mode == "cloud":
        if body.router_url:
            setup_data["router_url"] = body.router_url.rstrip("/")
            setup_data["router_public_url"] = body.router_url.rstrip("/")
        if body.router_jwks_url:
            setup_data["router_jwks_url"] = body.router_jwks_url
        if body.router_service_token:
            setup_data["router_service_token"] = body.router_service_token

    if body.summarize_enabled:
        setup_data["llm_provider"] = body.llm_provider
        if body.llm_api_key:
            setup_data["llm_api_key"] = body.llm_api_key
        if body.llm_base_url:
            setup_data["llm_base_url"] = body.llm_base_url
        if body.llm_model:
            setup_data["llm_model"] = body.llm_model
    else:
        setup_data["llm_provider"] = "disabled"

    if body.http_proxy:
        setup_data["http_proxy"] = body.http_proxy
    if body.https_proxy:
        setup_data["https_proxy"] = body.https_proxy

    # 保存配置
    save_setup_config(config.vault_data_path, setup_data)
    logger.info("Setup wizard config saved: auth_mode=%s", body.auth_mode)

    # selfhost 模式：初始化或更新 admin 密码
    restart_required = True
    if body.auth_mode == "selfhost":
        try:
            from hemory_vault.auth.admin_store import AdminStore
            store = AdminStore(config.vault_data_path)
            if not store.is_initialized():
                store.setup_admin(body.admin_password)
                logger.info("Admin account initialized via wizard")
            else:
                store.change_password(body.admin_password)
                logger.info("Admin password updated via wizard")
        except Exception as e:
            logger.warning("Could not initialize/update admin store: %s (will be done after restart)", e)

    return JSONResponse({
        "ok": True,
        "restart_required": restart_required,
        "message": "设置已保存，请重启 Vault 以应用新配置",
    })
