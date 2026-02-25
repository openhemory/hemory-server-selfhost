"""
Admin Page — Vault 管理页面（生成 QR 连接码 + 网络设置）
"""
import logging
import secrets
import base64

from fastapi import APIRouter, Request, HTTPException, status
from fastapi.responses import HTMLResponse, JSONResponse
from pydantic import BaseModel

from hemory_vault.config import load_config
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
    if not config.admin_password:
        return False
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Basic "):
        return False
    try:
        decoded = base64.b64decode(auth[6:]).decode("utf-8")
        username, password = decoded.split(":", 1)
        return username == "admin" and secrets.compare_digest(password, config.admin_password)
    except Exception:
        return False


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
      <input type="text" id="lan-ip" placeholder="例如 10.17.0.178" />
      <div class="detected" id="detected-ip"></div>
      <div class="hint">Docker 内自动检测可能不准确，可手动修改为宿主机真实局域网 IP</div>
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
    document.getElementById('lan-ip').value = data.lan_ip || '';
    if (data.detected_ip) {
      document.getElementById('detected-ip').textContent = '自动检测: ' + data.detected_ip;
    }
  } catch (e) {
    console.error('loadNetwork error:', e);
  }
}

async function saveNetwork() {
  const netStatus = document.getElementById('net-status');
  const lanIp = document.getElementById('lan-ip').value.trim();
  netStatus.textContent = '保存中...';
  netStatus.className = '';
  try {
    const resp = await fetch('/admin/network', {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ lan_ip: lanIp })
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
});
</script>
</body>
</html>"""


@router.get("/", response_class=HTMLResponse)
async def admin_page(request: Request):
    """Vault 管理页面"""
    if not config.admin_password:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Admin page is disabled (no admin_password configured)",
        )

    if not _check_admin_auth(request):
        return HTMLResponse(
            status_code=401,
            content="Unauthorized",
            headers={"WWW-Authenticate": 'Basic realm="Hemory Vault Admin"'},
        )

    vault_id = get_or_create_vault_id(config)
    html = (
        ADMIN_HTML
        .replace("{{VAULT_NAME}}", config.vault_name)
        .replace("{{VAULT_ID}}", vault_id)
        .replace("{{PORT}}", str(config.port))
    )
    return HTMLResponse(content=html)


class NetworkSaveRequest(BaseModel):
    lan_ip: str = ""


@router.get("/admin/network")
async def get_network_settings(request: Request):
    """获取当前网络地址信息"""
    if not _check_admin_auth(request):
        raise HTTPException(status_code=401, detail="Unauthorized")

    vault_id = get_or_create_vault_id(config)
    tunnel_url = f"https://{vault_id[-12:]}.hemory.net"
    detected_ip = detect_lan_ip()
    net_settings = load_network_settings(config.vault_data_path)
    lan_ip = net_settings.get("lan_ip") or detected_ip or ""

    return JSONResponse({
        "tunnel_url": tunnel_url,
        "lan_ip": lan_ip,
        "detected_ip": detected_ip,
        "port": config.port,
    })


@router.post("/admin/network")
async def save_network_settings_api(body: NetworkSaveRequest, request: Request):
    """保存局域网地址设置"""
    if not _check_admin_auth(request):
        raise HTTPException(status_code=401, detail="Unauthorized")

    lan_ip = body.lan_ip.strip()
    if lan_ip:
        # Basic IP format validation
        import re
        if not re.match(r"^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$", lan_ip):
            raise HTTPException(status_code=400, detail="无效的 IP 地址格式")

    settings = load_network_settings(config.vault_data_path)
    if lan_ip:
        settings["lan_ip"] = lan_ip
    else:
        settings.pop("lan_ip", None)
    save_network_settings(config.vault_data_path, settings)

    lan_url = f"http://{lan_ip}:{config.port}" if lan_ip else ""
    return JSONResponse({"ok": True, "lan_ip": lan_ip, "lan_url": lan_url})
