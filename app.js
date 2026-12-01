'use strict';

/* ===================== 原生桥 ===================== */
let seq = 0;
const pend = {};

function call(method, payload) {
  return new Promise((resolve, reject) => {
    const id = 'c' + (++seq);
    pend[id] = { resolve, reject };
    try {
      Android.call(id, method, JSON.stringify(payload || {}));
    } catch (e) {
      delete pend[id];
      reject(e);
      return;
    }
    setTimeout(() => {
      if (pend[id]) {
        delete pend[id];
        reject(new Error('操作超时（' + method + '）'));
      }
    }, 22000);
  });
}

window.__bridgeResult = function (id, res) {
  const p = pend[id];
  if (!p) return;
  delete pend[id];
  p.resolve(res);
};

/* ===================== 状态 ===================== */
const S = { ifaces: [], iface: null, root: false, dev: null, cfg: null, busy: false };
const $ = (id) => document.getElementById(id);

function toast(msg, ms) {
  const t = $('toast');
  t.textContent = msg;
  t.style.display = 'block';
  clearTimeout(t._t);
  t._t = setTimeout(() => { t.style.display = 'none'; }, ms || 2200);
}

function busy(on, tip) {
  S.busy = on;
  ['btnSearch', 'btnSearchAt', 'manualIp', 'btnApply', 'btnFactory', 'btnGet', 'btnRefresh'].forEach(id => {
    const el = $(id);
    if (el) el.disabled = on;
  });
  if (on && tip) toast(tip, 6000);
}

/* ===================== IP 输入 ===================== */
function buildIp(box) {
  box.innerHTML = '';
  for (let i = 0; i < 4; i++) {
    if (i) {
      const d = document.createElement('span');
      d.textContent = '.';
      box.appendChild(d);
    }
    const inp = document.createElement('input');
    inp.maxLength = 3;
    inp.inputMode = 'numeric';
    inp.addEventListener('focus', () => inp.select());
    inp.addEventListener('input', () => {
      inp.value = inp.value.replace(/[^\d]/g, '');
      if (inp.value.length >= 3) {
        const nx = inp.nextElementSibling && inp.nextElementSibling.nextElementSibling;
        if (nx) nx.focus();
      }
    });
    inp.addEventListener('blur', () => {
      if (inp.value === '') return;
      let v = Number(inp.value);
      if (v > 255) v = 255;
      inp.value = String(v);
    });
    box.appendChild(inp);
  }
}

function getIp(box) {
  const parts = [...box.querySelectorAll('input')].map(i => {
    let v = Number(i.value || 0);
    if (v > 255) v = 255;
    return v;
  });
  while (parts.length < 4) parts.push(0);
  return parts.join('.');
}

function setIp(box, str) {
  const p = String(str || '0.0.0.0').split('.');
  [...box.querySelectorAll('input')].forEach((i, k) => { i.value = p[k] !== undefined ? p[k] : ''; });
}

/* ===================== 下拉选项 ===================== */
function fillSelects() {
  const modes = ['TCP SERVER', 'TCP CLIENT', 'UDP SERVER', 'UDP CLIENT'];
  const bauds = [300, 600, 1200, 2400, 4800, 9600, 14400, 19200, 38400, 57600,
    115200, 230400, 460800, 921600];

  [1, 2].forEach(p => {
    $('netmode' + p).innerHTML = modes.map((m, i) => `<option value="${i}">${m}</option>`).join('');
    $('baud' + p).innerHTML = bauds.map(b => `<option value="${b}">${b}</option>`).join('');
    $('databits' + p).innerHTML = [5, 6, 7, 8].map(n => `<option value="${n}">${n}</option>`).join('');
    // 官方 CH912XCFGDLL.H：bStopBits 1=1个停止位，2=2个停止位（1 基准）
    $('stopbits' + p).innerHTML = '<option value="1">1</option><option value="2">2</option>';
    $('parity' + p).innerHTML =
      '<option value="4">无校验</option><option value="0">奇校验</option>' +
      '<option value="1">偶校验</option><option value="2">MARK</option><option value="3">SPACE</option>';
  });

  ['ipDev', 'ipMask', 'ipGw', 'ipDest1', 'ipDest2'].forEach(id => buildIp($(id)));
}

/** 保证波特率不在列表里也能显示原值 */
function setBaud(p, v) {
  const sel = $('baud' + p);
  const s = String(v);
  if (![...sel.options].some(o => o.value === s)) {
    const o = document.createElement('option');
    o.value = s;
    o.textContent = s;
    sel.appendChild(o);
  }
  sel.value = s;
}

function setSelectNum(sel, v) {
  const s = String(v);
  if (![...sel.options].some(o => o.value === s)) {
    const o = document.createElement('option');
    o.value = s;
    o.textContent = s;
    sel.appendChild(o);
  }
  sel.value = s;
}

/* ===================== 网卡 ===================== */
async function loadIfaces() {
  const r = await call('interfaces');
  if (!r.ok) { $('ifaceInfo').textContent = '读取网卡失败：' + (r.msg || ''); return; }
  S.ifaces = r.interfaces || [];
  S.root = !!r.root;

  const sel = $('iface');
  if (!S.ifaces.length) {
    sel.innerHTML = '<option>（未检测到网卡）</option>';
    $('ifaceInfo').textContent = '未检测到以太网/Wi-Fi 网卡，请先插好 Type-C 转网口设备';
    S.iface = null;
    return;
  }
  sel.innerHTML = S.ifaces.map((it, i) =>
    `<option value="${i}">${it.label} · ${it.noIp ? '未配置 IP' : it.ip}</option>`).join('');
  sel.onchange = () => { applyIface(S.ifaces[Number(sel.value)]); };
  applyIface(S.ifaces[0]);
}

function applyIface(it) {
  S.iface = it;
  if (!it) return;
  if (it.noIp) {
    $('ifaceInfo').innerHTML =
      `<span style="color:#e0453a">该网卡还没有 IPv4 地址</span>　MAC ${it.mac || '—'}` +
      `<br>${S.root ? '点“修改本机 IP”给它配一个与 CH9121 同网段的地址（如 192.168.1.50）'
        : '点“系统以太网设置”在系统里给它配静态 IP（与 CH9121 同网段，如 192.168.1.50）'}`;
    return;
  }
  const linkLocal = String(it.ip || '').indexOf('169.254.') === 0;
  $('ifaceInfo').innerHTML =
    `${it.ip}/${it.prefix}  掩码 ${it.mask}  广播 ${it.broadcast}  MAC ${it.mac || '—'}` +
    (S.root ? '  ·  已 root' : '') +
    (linkLocal ? '<br><span style="color:#b1362a">这是链路本地地址（DHCP 没拿到）——'
      + '把 CH9121 设成 169.254.1.200 就能直接通信，或开「以太网共享」</span>' : '');
}

/* ===================== 设备列表 ===================== */
function diagHtml(diag) {
  if (!diag) return '';
  const tg = (diag.targets || []).join(' , ') || '—';
  const notes = (diag.notes || []).filter(x => x);
  return `<div class="diag">
      已发送 <b>${diag.sent || 0}</b> 包 · 收到 <b>${diag.frames || 0}</b> 帧
      （本协议 ${diag.flagFrames || 0}）· 通道 ${diag.channels || 0}
      <br>目标：${escapeHtml(tg)}
      ${notes.length ? '<br>' + notes.map(n => escapeHtml(n)).join('<br>') : ''}
    </div>`;
}

/* ===================== 网段判断 ===================== */
function ipToInt(s) {
  const p = String(s || '').split('.').map(n => Number(n) & 255);
  if (p.length !== 4 || p.some(n => isNaN(n))) return -1;
  return ((p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]) >>> 0;
}

function sameSubnet(a, b, prefix) {
  const ia = ipToInt(a), ib = ipToInt(b);
  if (ia < 0 || ib < 0) return true;
  const p = Number(prefix) || 24;
  const m = p >= 32 ? 0xFFFFFFFF : ((0xFFFFFFFF << (32 - p)) >>> 0);
  return (ia & m) === (ib & m);
}

async function search(manualIp) {
  if (S.busy) return;
  if (!S.iface) { toast('没有可用网卡'); return; }
  if (S.iface.noIp) { toast('该网卡还没有 IPv4 地址，请先点“修改本机 IP”'); return; }
  const ip = (typeof manualIp === 'string' ? manualIp : ($('manualIp') ? $('manualIp').value : '')).trim();
  busy(true, ip ? '正在直连 ' + ip + ' …' : '正在搜索设备（约 3 秒）…');
  if (ip && !sameSubnet(S.iface.ip, ip, S.iface.prefix)) {
    toast(ip + ' 与本机 ' + S.iface.ip + '/' + S.iface.prefix + ' 不同网段：请求可能到得了，回复多半回不来', 4000);
  }
  try {
    const r = await call('search', {
      ifaceIp: S.iface.ip, bcast: S.iface.broadcast, ip: ip, waitMs: 3600
    });
    if (!r.ok) { toast('搜索失败：' + (r.msg || ''), 4000); return; }
    renderDevices(r.devices || [], r.diag);
    if (!r.devices || !r.devices.length) {
      toast(ip ? ('直连 ' + ip + ' 无应答，请看下方统计') : '未发现设备，请看下方发送/接收统计', 4000);
    }
  } catch (e) {
    toast(e.message, 4000);
  } finally {
    busy(false);
  }
}

function emptyHint(diag) {
  if (!diag) return '';
  const sent = Number(diag.sent || 0), frames = Number(diag.frames || 0), flag = Number(diag.flagFrames || 0);
  if (sent > 0 && frames === 0) {
    const mis = S.iface && S.iface.ip ? `当前网卡 ${S.iface.ip}/${S.iface.prefix}` : '';
    return `<div class="hintbox">
      已发出 <b>${sent}</b> 个请求，<b>一帧都没收到</b>。按可能性排：<br>
      1. 网段不一致（${mis}）：模块能收到广播，但回的是<u>单播</u> ACK 到本机地址，没有回程路由就丢了；<br>
      2. 网线/转接头没通（看网口灯是否亮）或模块没上电；<br>
      3. 模块 IP 已被改成别的网段，广播覆盖不到——用「直连搜索」填它的 IP 试。
    </div>`;
  }
  if (frames > 0 && flag === 0) {
    return `<div class="hintbox">
      收到 ${frames} 帧但没有一帧带 <b>CH9121_CFG_FLAG</b> 标识：可能是别的程序占用了 60000 端口，
      或网内其它广播设备在回包（不影响，忽略即可）。
    </div>`;
  }
  return '';
}

function renderDevices(list, diag) {
  const box = $('devList');
  box.innerHTML = '';
  if (!list.length) {
    box.innerHTML = '<div class="empty">未发现设备</div>' + emptyHint(diag) + diagHtml(diag);
    return;
  }
  if (diag) {
    const d = document.createElement('div');
    d.innerHTML = diagHtml(diag);
    box.appendChild(d.firstChild);
  }
  list.forEach(d => {
    const el = document.createElement('div');
    el.className = 'dev';
    el.dataset.mac = d.mac;
    const ver = (d.ver === null || d.ver === undefined) ? '—' :
      ((d.ver >> 4) & 0x0F) + '.' + (d.ver & 0x0F);
    el.innerHTML = `<div class="l">
        <div class="n">${escapeHtml(d.name || 'CH9121')}</div>
        <div class="s">${d.ip}　${d.mac}</div>
      </div>
      <div class="r">ver<br>${ver}</div>
      <button class="go">读取</button>`;
    el.onclick = () => loadDev(d, el);
    box.appendChild(el);
  });
}

function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, c => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
  }[c]));
}

async function loadDev(d, el) {
  if (S.busy) return;
  document.querySelectorAll('.dev').forEach(x => x.classList.remove('on'));
  if (el) el.classList.add('on');
  S.dev = d;
  busy(true, '正在读取配置…');
  try {
    const r = await call('get', {
      mac: d.mac, ip: d.ip, ifaceIp: S.iface.ip, bcast: S.iface.broadcast
    });
    if (!r.ok) { toast('读取失败：' + (r.msg || '')); return; }
    S.cfg = r.config;
    fillForm(r.config);
    $('cfgCard').style.display = '';
    $('cfgTitle').textContent = (r.config.name || 'CH9121') + ' · ' + d.ip;
    $('cfgCard').scrollIntoView({ behavior: 'smooth', block: 'start' });
  } catch (e) {
    toast(e.message);
  } finally {
    busy(false);
  }
}

/* ===================== 表单 ===================== */
function fillForm(c) {
  $('devName').value = c.name || '';
  $('dhcp').checked = !!c.dhcp;
  setIp($('ipDev'), c.ip);
  setIp($('ipMask'), c.mask);
  setIp($('ipGw'), c.gw);
  $('comcfg').checked = !!c.comcfg;
  $('metaInfo').textContent =
    `MAC ${c.mac}　硬件 ${c.hwVer}　软件 ${c.swVer}　型号 ${c.devType}`;
  fillPort(1, c.port1 || {});
  fillPort(2, c.port2 || {});
}

function setStopBits(p, raw) {
  const sb = $('stopbits' + p);
  let n = Number(raw);
  if (!Number.isFinite(n) || n <= 0) n = 1;
  // 设备返回非 1/2 的值时原样保留，避免回写时改掉设备参数
  if (!sb.querySelector(`option[value="${n}"]`)) {
    const o = document.createElement('option');
    o.value = n;
    o.textContent = `未知(${n})`;
    sb.appendChild(o);
  }
  sb.value = String(n);
}

function fillPort(p, v) {
  setSelectNum($('netmode' + p), v.netmode == null ? 0 : v.netmode);
  $('randport' + p).checked = !!v.randport;
  $('localport' + p).value = v.localport == null ? 0 : v.localport;
  $('destmode' + p).value = v.dnsflag ? 'domain' : 'ip';
  setIp($('ipDest' + p), v.destip || '0.0.0.0');
  $('domain' + p).value = v.domain || '';
  $('destport' + p).value = v.destport == null ? 0 : v.destport;
  setBaud(p, v.baud == null ? 9600 : v.baud);
  setSelectNum($('databits' + p), v.databits == null ? 8 : v.databits);
  setStopBits(p, v.stopbits == null ? 1 : v.stopbits);
  setSelectNum($('parity' + p), v.parity == null ? 4 : v.parity);
  $('phychange' + p).checked = !!v.phychange;
  $('rxlen' + p).value = v.rxlen == null ? 1024 : v.rxlen;
  $('rxto' + p).value = v.rxtimeout == null ? 0 : v.rxtimeout;
  $('resetctrl' + p).checked = !!v.resetctrl;
  $('enable' + p).checked = !!v.enable;
  applyDestMode(p);
}

/* 设备名/域名在芯片里是定长 char 数组，官方上位机按 ANSI(GBK) 写入，
   1 个汉字占 2 字节。按字节预算，避免中文被截成半个字。 */
function gbkLen(str) {
  let n = 0;
  for (const ch of str) n += (ch.codePointAt(0) < 0x80 ? 1 : 2);
  return n;
}

function clipByGbk(str, limit) {
  let out = '', n = 0;
  for (const ch of str) {
    const w = ch.codePointAt(0) < 0x80 ? 1 : 2;
    if (n + w > limit) break;
    out += ch; n += w;
  }
  return out;
}

function bindByteLimit(input, limit, label) {
  if (!input) return;
  const fix = () => {
    if (gbkLen(input.value) > limit) {
      input.value = clipByGbk(input.value, limit);
      toast(`${label}最多 ${limit} 字节（中文按 2 字节计）`);
    }
  };
  input.addEventListener('input', fix);
  input.addEventListener('blur', fix);
}

function applyDestMode(p) {
  const dom = $('destmode' + p).value === 'domain';
  $('rowDest' + p).style.display = dom ? 'none' : '';
  $('rowDom' + p).style.display = dom ? '' : 'none';
  const nt = $('dnsnote' + p);
  if (nt) nt.style.display = dom ? '' : 'none';
}

function readPort(p) {
  return {
    netmode: Number($('netmode' + p).value),
    randport: $('randport' + p).checked ? 1 : 0,
    localport: Number($('localport' + p).value || 0),
    destip: getIp($('ipDest' + p)),
    destport: Number($('destport' + p).value || 0),
    baud: Number($('baud' + p).value || 9600),
    databits: Number($('databits' + p).value),
    stopbits: Number($('stopbits' + p).value),
    parity: Number($('parity' + p).value),
    phychange: $('phychange' + p).checked ? 1 : 0,
    rxlen: Number($('rxlen' + p).value || 0),
    rxtimeout: Number($('rxto' + p).value || 0),
    resetctrl: $('resetctrl' + p).checked ? 1 : 0,
    enable: $('enable' + p).checked ? 1 : 0,
    dnsflag: $('destmode' + p).value === 'domain' ? 1 : 0,
    domain: $('destmode' + p).value === 'domain' ? ($('domain' + p).value || '') : ''
  };
}

function readForm() {
  const c = Object.assign({}, S.cfg || {});
  c.name = $('devName').value;
  c.dhcp = $('dhcp').checked ? 1 : 0;
  c.ip = getIp($('ipDev'));
  c.mask = getIp($('ipMask'));
  c.gw = getIp($('ipGw'));
  c.comcfg = $('comcfg').checked ? 1 : 0;
  c.port1 = readPort(1);
  c.port2 = readPort(2);
  return c;
}

/* ===================== 下发 / 复位 ===================== */
async function applyConfig() {
  if (S.busy) return;
  if (!S.dev) { toast('请先选择设备'); return; }
  if (!S.cfg || !S.cfg.raw) { toast('请先读取设备配置'); return; }
  const c = readForm();
  busy(true, '正在下发配置…');
  try {
    const r = await call('set', {
      mac: S.dev.mac, ip: S.dev.ip, config: c, ifaceIp: S.iface.ip, bcast: S.iface.broadcast
    });
    if (!r.ok) { toast('下发失败：' + (r.msg || '')); return; }
    toast('配置已下发，设备重启中…');
    setTimeout(search, 2600);
  } catch (e) {
    toast(e.message);
  } finally {
    busy(false);
  }
}

function confirmDialog(title, desc, okText, danger, onOk) {
  const dlg = $('dialog');
  dlg.innerHTML = `<h3>${title}</h3><div class="desc">${desc}</div>
    <div class="btns">
      <button class="btn grow" id="dlgCancel">取消</button>
      <button class="btn grow ${danger ? 'danger' : 'primary'}" id="dlgOk">${okText}</button>
    </div>`;
  $('mask').style.display = 'flex';
  $('dlgCancel').onclick = closeDialog;
  $('dlgOk').onclick = () => { closeDialog(); onOk(); };
}

function closeDialog() { $('mask').style.display = 'none'; }

function factoryReset() {
  if (!S.dev) { toast('请先选择设备'); return; }
  confirmDialog('恢复出厂设置',
    `将把 <b>${S.dev.mac}</b> 的所有参数复位，设备 IP 会回到 <b>192.168.1.200</b>。<br>确定继续？`,
    '确定恢复', true, async () => {
      busy(true, '正在恢复出厂…');
      try {
        const r = await call('reset', {
          mac: S.dev.mac, ip: S.dev.ip, ifaceIp: S.iface.ip, bcast: S.iface.broadcast
        });
        toast(r.ok ? r.msg : ('失败：' + (r.msg || '')));
      } catch (e) {
        toast(e.message);
      } finally {
        busy(false);
      }
    });
}

/* ===================== 修改本机 IP ===================== */
/** 建议一个和 CH9121 同网段的地址 */
function suggestIp(it) {
  if (!it.noIp && it.ip) return it.ip;
  const devIp = (S.dev && S.dev.ip) ? String(S.dev.ip) : '';
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(devIp)) {
    const p = devIp.split('.');
    return p[0] + '.' + p[1] + '.' + p[2] + '.50';
  }
  return '192.168.1.50';
}

function openIpDialog() {
  if (!S.iface) { toast('没有可用网卡'); return; }
  const cur = S.iface;
  const isUsb = cur.kind === 'usb';
  const mask = cur.mask || '255.255.255.0';
  const sug = suggestIp(cur);
  const curDesc = cur.noIp ? '未配置 IP' : cur.ip + '/' + cur.prefix;
  const gw = sug.split('.').slice(0, 3).join('.') + '.1';
  const adbCmds = [
    '# 1. 看接口名和当前配置',
    'adb shell ip addr show',
    'adb shell dumpsys ethernet',
    '',
    '# 2. 设静态 IP（Android 11+ 的 ethernet 服务，uid shell 有权限才成功）',
    `adb shell cmd ethernet set-static-ip ${cur.name} ${sug} ${cur.prefix || 24} ${gw}`,
    '',
    '# 3. 改回 DHCP',
    `adb shell cmd ethernet set-config ${cur.name} dhcp`
  ].join('\n');

  if (!S.root) {
    // 非 root：内置网口 / USB 网口权限一样，App 都改不了；但 USB 网口可以在系统以太网页改
    $('dialog').innerHTML = `
      <h3>修改本机 IP</h3>
      <div class="desc">网卡：<b>${escapeHtml(cur.name)}</b>${isUsb ? '（USB 网卡）' : ''}　当前 ${curDesc}</div>
      <div class="note">
        <b>为什么改不了：</b>改网卡地址的权限只在系统（netd）手里，普通 App 无论接内置网口还是 Type-C 转网口都没有，必须 root。<br>
        <b>USB 网口有免 root 的路：</b>它插上后由系统「以太网」服务托管，只要设置里有这一页，就能在里面直接填静态 IP。
      </div>
      <ol class="steps">
        <li>点下面 <b>打开以太网设置</b>；一加/ColorOS 也可能在「设置 → 网络与互联网 → 以太网」，或直接搜“以太网”</li>
        <li>选中网卡 <b>${escapeHtml(cur.name)}</b>，把 IP 模式从 DHCP 改成 <b>静态</b></li>
        <li>IP 填 <b>${sug}</b>，掩码 <b>${mask}</b>，网关留空或与设备同网关</li>
        <li>回来点顶部「刷新」，网卡显示 ${sug} 后就能搜索设备了</li>
      </ol>
      <details class="adb">
        <summary>没这一页？试 adb（免 root，需开无线调试）</summary>
        <pre id="adbCmd">${escapeHtml(adbCmds)}</pre>
        <button class="btn sm" id="dlgAdbCopy">复制命令</button>
        <div class="desc" style="margin:8px 0 0">
          无线调试：开发者选项 → 无线调试 → 配对码配对，电脑上 <code>adb pair 手机IP:端口</code> 后
          <code>adb connect</code>。零售固件上 <code>cmd ethernet</code> 常被权限挡住（permission denied），
          那就走下面第 2、3 条。
        </div>
      </details>
      <div class="desc">第 2 招 <b>以太网共享（最推荐）</b>：开「以太网共享」后手机会把网口设成
        <code>192.168.42.129/24</code> 并自己当 DHCP。把 CH9121 设成 <b>DHCP</b>（电脑版工具改一次即可）或静态
        <code>192.168.42.50</code>，手机端就能直接搜索。<br>
        <button class="btn sm" id="dlgTether" style="margin-top:6px">打开网络共享设置</button></div>
      <div class="desc">第 3 招 <b>不改手机</b>：网线接路由器/交换机让系统自动分地址；或用电脑版工具先把
        CH9121 改成手机网卡所在网段，手机端固定用「直连搜索」。</div>
      <div class="btns">
        <button class="btn grow" id="dlgCopy">复制参数</button>
        <button class="btn grow primary" id="dlgSys">打开以太网设置</button>
      </div>`;
    $('mask').style.display = 'flex';

    $('dlgCopy').onclick = async () => {
      const text = `网卡 ${cur.name}\nIP ${sug}\n掩码 ${mask}\n网关 0.0.0.0`;
      const r = await call('copy', { text });
      toast(r.ok ? '参数已复制到剪贴板' : '复制失败：' + (r.msg || ''));
    };
    if ($('dlgTether')) $('dlgTether').onclick = async () => {
      const r = await call('tethersettings');
      if (r.ok) toast('已打开：' + (r.opened || '设置页') + '，找「以太网共享」', 3200);
      else toast('打不开该页面，请手动进入 设置 → 个人热点 / 网络共享', 3200);
    };
    $('dlgAdbCopy').onclick = async () => {
      const r = await call('copy', { text: adbCmds });
      toast(r.ok ? 'adb 命令已复制' : '复制失败：' + (r.msg || ''));
    };
    $('dlgSys').onclick = async () => {
      closeDialog();
      const r = await call('ethsettings');
      if (r.ok) toast('已打开：' + (r.opened || '设置页'), 2600);
      else toast('打不开设置页，请手动进入 设置 → 网络 → 以太网', 3000);
    };
    return;
  }

  const rootTip = '已检测到 root 权限，可直接修改网卡地址（系统 DHCP 可能会再次覆盖，改完请立即操作设备）。';

  $('dialog').innerHTML = `
    <h3>修改本机 IP</h3>
    <div class="desc">网卡：<b>${escapeHtml(cur.name)}</b>${isUsb ? '（USB 网卡）' : ''}　当前 ${curDesc}</div>
    <div class="frow"><label>IP 地址</label><input id="dlgIp" class="txt grow"
      value="${cur.noIp ? sug : cur.ip}"></div>
    <div class="frow"><label>子网掩码</label><input id="dlgMask" class="txt grow" value="${mask}"></div>
    <div class="frow"><label>网关</label><input id="dlgGw" class="txt grow" value="0.0.0.0"></div>
    <div class="desc" id="dlgPreview" style="margin-top:6px"></div>
    <div class="desc" style="margin-top:12px">${rootTip}</div>
    <div class="btns">
      <button class="btn grow" id="dlgCancel">关闭</button>
      <button class="btn grow" id="dlgDhcp">恢复DHCP</button>
      <button class="btn grow primary" id="dlgIpOk">应用</button>
    </div>`;
  $('mask').style.display = 'flex';
  $('dlgCancel').onclick = closeDialog;

  $('dlgIpOk').onclick = async () => {
    const ip = $('dlgIp').value.trim();
    const msk = $('dlgMask').value.trim();
    const gw = $('dlgGw').value.trim();
    if (!/^\d+\.\d+\.\d+\.\d+$/.test(ip) || !/^\d+\.\d+\.\d+\.\d+$/.test(msk)) {
      toast('IP / 掩码格式不正确');
      return;
    }
    closeDialog();
    toast('正在设置 IP…');
    const r = await call('setip', {
      iface: cur.name, ip, prefix: maskToPrefix(msk), gw: gw === '0.0.0.0' ? '' : gw
    });
    toast(r.ok ? ('已设置：' + ip) : ('失败：' + (r.msg || '')), 3000);
    setTimeout(loadIfaces, 1200);
  };
  $('dlgDhcp').onclick = async () => {
    closeDialog();
    const r = await call('dhcp', { iface: cur.name });
    toast(r.ok ? '已清空静态地址，正在重新 DHCP' : ('失败：' + (r.msg || '')), 2600);
    setTimeout(loadIfaces, 2500);
  };
}

function maskToPrefix(mask) {
  const parts = mask.split('.').map(Number);
  let bits = 0;
  for (const p of parts) bits += ((p & 0xFF).toString(2).match(/1/g) || []).length;
  return bits;
}

/* ===================== 环境诊断 ===================== */
async function loadEnv() {
  const out = $('envOut');
  if (!out) return;
  let r;
  try {
    r = await call('env');
  } catch (e) {
    out.textContent = '读取失败：' + e.message;
    return;
  }
  if (!r.ok) { out.textContent = '读取失败：' + (r.msg || ''); return; }

  const L = [];
  L.push('系统 ' + r.android + '　' + r.model + '　root ' + (r.root ? '是' : '否'));
  L.push('UA ' + navigator.userAgent);
  L.push('');
  L.push('【内核网口 /sys/class/net】');
  const sys = r.sysnet || [];
  if (!sys.length) L.push('  （读不到，可能被 SELinux 拦截）');
  sys.forEach(n => L.push('  ' + n.name + '  state=' + n.state + '  carrier=' + n.carrier + '  mac=' + n.mac));
  L.push('');
  L.push('【系统网卡 API】');
  (r.ifaces || []).forEach(n =>
    L.push('  ' + n.name + '  up=' + n.up + '  mtu=' + n.mtu + '  ' + (n.addrs || '无地址') + '  ' + (n.mac || '-')));
  L.push('');
  L.push('【USB 设备】');
  const usb = r.usb || [];
  if (!usb.length) L.push('  （无）');
  usb.forEach(u => L.push('  ' + u.id + (u.name ? '  ' + u.name : '') + (u.vendor ? '  (' + u.vendor + ')' : '')));
  out.textContent = L.join('\n');
}

/* ===================== 初始化 ===================== */
window.addEventListener('DOMContentLoaded', () => {
  fillSelects();

  $('btnSearch').onclick = () => search();
  if ($('btnSearchAt')) $('btnSearchAt').onclick = () => {
    const ip = ($('manualIp').value || '').trim();
    if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(ip)) { toast('请输入设备 IP，如 192.168.0.178'); return; }
    search(ip);
  };
  $('btnApply').onclick = applyConfig;
  $('btnFactory').onclick = factoryReset;
  $('btnSetIp').onclick = openIpDialog;
  $('btnEth').onclick = async () => {
    const r = await call('ethsettings');
    if (r.ok) toast('已打开：' + (r.opened || '设置页'), 2600);
    else toast('无法打开设置页，请手动进入 设置 → 网络 → 以太网');
  };
  $('btnRefresh').onclick = () => { loadIfaces().then(() => toast('网卡已刷新')); };
  if ($('btnEnv')) $('btnEnv').onclick = () => loadEnv();
  $('btnGet').onclick = () => { if (S.dev) loadDev(S.dev, document.querySelector('.dev.on')); };

  document.querySelectorAll('.seg-i').forEach(t => {
    t.onclick = () => {
      document.querySelectorAll('.seg-i').forEach(x => x.classList.remove('active'));
      t.classList.add('active');
      ['base', 'p1', 'p2'].forEach(k => {
        $('pane-' + k).style.display = (k === t.dataset.tab) ? '' : 'none';
      });
    };
  });

  [1, 2].forEach(p => {
    $('destmode' + p).onchange = () => applyDestMode(p);
    applyDestMode(p);
    bindByteLimit($('domain' + p), 32, '域名');
  });
  bindByteLimit($('devName'), 20, '设备名');

  $('mask').onclick = (e) => { if (e.target.id === 'mask') closeDialog(); };

  loadIfaces().catch(e => toast(e.message));
  loadEnv();  // 启动即读一次，出问题直接截图即可
});
