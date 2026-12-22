const frame = document.querySelector('.phone')
const switchers = [...document.querySelectorAll('.screens button')]
const previews = {
  phone: ['yunpad.webp','云板 iPhone 主界面，顶部显示 Antigravity 图标与会话快捷条，底部按键带长按提示'],
  outer: ['duo-outer.webp','iPhone Duo 外屏的紧凑面板，显示 Antigravity 图标与会话快捷条'],
  inner: ['duo-inner.webp','iPhone Duo 展开后，左侧触控，右侧输入和快捷键'],
  menu: ['return.webp','长按回车，组合键菜单对准回车键']
}
let selected = 'phone'
switchers.forEach(button => {
  button.onclick = async () => {
    const mode = button.dataset.screen
    selected = mode
    const image = new Image()
    const [src, alt] = previews[mode]
    image.alt = alt
    image.src = src
    try {
      await image.decode()
    } catch {
      if (selected === mode) frame.setAttribute('aria-label', '预览暂时无法加载，请重试')
      return
    }
    frame.removeAttribute('aria-label')
    if (selected !== mode) return
    frame.dataset.screen = mode
    frame.querySelector('img').replaceWith(image)
    switchers.forEach(b => b.setAttribute('aria-pressed', b === button))
  }
})

const reduced = matchMedia('(prefers-reduced-motion: reduce)')
const logo = '<img class="logo" src="wave.svg" alt="">'
const cursor = '<svg class="cursor" viewBox="0 0 22 28" aria-hidden="true"><path fill="#091427" stroke="white" stroke-width="1.6" d="M2 2v21l6-6 4 9 5-2-4-9h8Z"/></svg>'
const eye = '<svg width="21" height="18" viewBox="0 0 24 20" aria-label="看屏中"><path d="M1 10Q12 -6 23 10Q12 26 1 10Z" fill="none" stroke="currentColor" stroke-width="2"/><circle cx="12" cy="10" r="4" fill="currentColor"/></svg>'
const button = (label, name, style = '') => `<button class="${style}" data-action="${name}">${label}</button>`
const clamp = (value, max = 100) => Math.max(0, Math.min(value, max))
function position(node, x, y) {
  node.style.left = x + '%'
  node.style.top = y + '%'
}

function selector(root, labels, change, active = 0) {
  root.classList.add('segments')
  root.setAttribute('role', 'group')
  root.innerHTML = labels.map(label => `<button>${label}</button>`).join('')
  const buttons = [...root.children]
  function select(index) {
    active = index
    buttons.forEach((item, i) => item.setAttribute('aria-pressed', i === index))
    root.style.setProperty('--index', index)
    change(index)
  }
  buttons.forEach((item, i) => {
    item.onclick = () => { if (i !== active) select(i) }
    item.onkeydown = event => {
      const delta = { ArrowRight: 1, ArrowLeft: -1, ArrowUp: -1, ArrowDown: 1 }[event.key]
      if (!delta) return
      event.preventDefault()
      const next = (i + delta + labels.length) % labels.length
      buttons[next].focus()
      select(next)
    }
  })
  root.style.setProperty('--count', labels.length)
  select(active)
}

// Each mount owns its pending callbacks. Detached scenes never resume.
function mount(root) {
  const pending = new Set()
  let frameId
  function later(fn, ms) {
    const id = setTimeout(() => {
      pending.delete(id)
      fn()
    }, ms)
    pending.add(id)
    return () => { clearTimeout(id); pending.delete(id) }
  }
  function stop() {
    pending.forEach(clearTimeout)
    pending.clear()
    cancelAnimationFrame(frameId)
  }
  function loop(fn) {
    cancelAnimationFrame(frameId)
    const start = performance.now()
    function tick(now) {
      if (reduced.matches || fn(now - start) === false) return
      frameId = requestAnimationFrame(tick)
    }
    frameId = requestAnimationFrame(tick)
  }
  const get = query => root.querySelector(query)
  const action = (name, fn) => {
    const item = get(`[data-action="${name}"]`)
    item.onclick = fn
    return item
  }
  const status = message => { get('.feedback').textContent = message }
  function scene({ title, copy, mac, phone, controls = '', message, menu = '云板', linked = true }) {
    stop()
    root.innerHTML = `
      <div class="theater ${linked ? 'linked' : ''}">
        <div class="monitor">
          <div class="menubar">${logo} Mac <span>${menu}</span></div>
          <div class="desktop">${mac}</div>
        </div>
        <svg class="arc" viewBox="0 0 140 100" aria-hidden="true">
          <path d="M2 88Q132 92 132 2"/><path class="pulse" d="M2 88Q132 92 132 2"/>
        </svg>
        <div class="handset">${phone}</div>
        <div class="signal">本地直连</div>
      </div>
      <div class="details"><h3>${title}</h3><p>${copy}</p>
        <div class="controls">${controls}</div>
        <div class="feedback" aria-live="polite">${message}</div>
      </div>`
  }
  return { get, action, status, scene, stop, loop, later }
}

function pairing({ get, action, scene, status }) {
  scene({
    title: '让两台设备相认',
    copy: '先在 Mac 菜单栏打开云板，再跟着演示试一次配对。',
    mac: '<div class="sheet"></div>', phone: '', linked: false,
    controls: '<ol class="steps"><li>授予辅助功能</li><li>LAN / AWDL 自动发现</li><li>核对 6 位设备码</li></ol>' + button('↻ 重新配对', 'reset'),
    message: ''
  })
  const mac = get('.sheet')
  const phone = get('.handset')
  function step(i) {
    get('.theater').classList.toggle('linked', i === 3)
    get('.signal').textContent = ['待授权', '附近设备', '等待确认', '本地直连'][i]
    get('.steps').querySelectorAll('li').forEach((item, n) => {
      item.className = n < i ? 'done' : n === i ? 'current' : ''
    })
    status([
      '在模拟 Mac 上授予权限，让云板可以操作键盘和鼠标。',
      '允许本地网络访问，同一 Wi-Fi 下或开启 Wi-Fi 和蓝牙后，在手机上选择附近的 Mac。',
      '对照两端号码，仅在一致时允许连接。',
      '已连接 · 下次可自动重连。随时可在 Mac 上撤销信任。'
    ][i])
    mac.innerHTML = [
      '允许云板控制这台 Mac？' + button('授予辅助功能', 'grant', 'primary'),
      logo + '等待 iPhone 选择这台 Mac',
      '信任这台 iPhone？<b class="digits">628 415</b>' + button('允许并记住', 'trust', 'primary'),
      logo + '<b>已信任 iPhone</b>'
    ][i]
    phone.innerHTML = logo + [
      '云板<small>等待 Mac</small>',
      '附近的电脑' + button('我的 Mac ›', 'choose'),
      '设备码<b class="digits">628 415</b>',
      '<b>已连接</b>我的 Mac'
    ][i]
    if (i < 3) action(['grant', 'choose', 'trust'][i], () => step(i + 1))
  }
  action('reset', () => step(0))
  step(0)
}

const gestures = ['单指移动', '双指右键', '双指 / 边缘滚动', '编程手势 · Tab 补全']
const hints = [
  '在模拟手机触控区拖动，观察 Mac 指针如何跟随指尖。',
  '双指同时轻点，打开右键菜单。用鼠标时单击触控区即可模拟。',
  '双指上下滑动，或从左右边缘单指起滑。鼠标可在触控区拖动。',
  '开启编程手势后，按住一指至少 0.2 秒，再用另一指轻点右侧发送 Tab。鼠标可点击右侧模拟。'
]
const files = ['设计稿', '旅行照片', '项目手记', '云板原型', '发布清单', '周末计划', '灵感速写', '录音片段', '下载项目']
function playground(ctx, mode, guide = false) {
  const { get, scene, action, status, loop, stop, later } = ctx
  const code = mode === 3
  scene({
    title: guide ? '指尖带动指针' : gestures[mode], copy: hints[mode],
    mac: code
      ? '<div class="editor"><b>Swift</b><pre>let pad = "云板"\npri<span>nt(pad)</span></pre></div>'
      : `<div class="files"><div>${files.map(file => `<div>${file}</div>`).join('')}</div></div>${cursor}
         <div class="context" hidden>打开<br>复制<br>显示简介</div>`,
    phone: '<b>触控板</b><button class="surface" aria-label="模拟触控板，按方向键或回车试用"><i></i><i></i><em></em></button>',
    controls: (guide ? button('双指右键', 'right') + button('滚动', 'scroll') : '') +
      button('暂停演示', 'auto', 'primary'),
    message: ''
  })
  const pad = get('.surface')
  const [first, second] = pad.querySelectorAll('i')
  const pointer = get('.cursor')
  const list = get('.files > div')
  const menu = get('.context')
  const contacts = new Map()
  let offset = 0, velocity = 0, auto, start, completed = false, resume = true
  let x = 40, y = 50
  function fingers(a, b, pair = false) {
    position(get('em'), parseFloat(first.style.left) || a, parseFloat(first.style.top) || b)
    position(first, a, b)
    second.hidden = !pair
    position(second, a + 28, b)
  }
  function move(a, b) {
    x = clamp(a, 92)
    y = clamp(b, 86)
    fingers(x, y)
    position(pointer, x, y)
  }
  function scroll(value) {
    offset = clamp(value, list.offsetHeight - list.parentElement.clientHeight)
    list.style.transform = `translateY(${-offset}px)`
  }
  function tap(on) {
    second.classList.toggle('pressed', on)
    if (code) get('pre').classList.toggle('complete', on)
    else menu.hidden = !on
  }
  function play(enabled) {
    stop()
    auto = enabled
    get('[data-action=auto]').textContent = enabled ? '暂停演示' : '继续演示'
    status(enabled ? '自动演示中 · 触碰即可接管' : '手动体验 · 可随时继续演示')
    if (!enabled) return
    if (menu) menu.hidden = true
    if (list) list.style.transition = ''
    if (reduced.matches) {
      sample()
      return
    }
    loop(time => {
      const t = time % 3400 / 3400
      const wave = Math.cos(t * Math.PI * 2)
      if (mode === 0) move(46 - 29 * wave, 48 + 26 * Math.sin(t * Math.PI * 2))
      if (mode === 2) {
        fingers(33, 48 + 30 * wave, true)
        scroll(95 * (1 - wave))
      }
      if (mode === 1 || code) {
        fingers(34, 55, !code || t > .25 && t < .48)
        first.classList.toggle('pressed', !code && t > .25 && t < .48)
        tap(t > .3 && t < .86)
      }
    })
  }
  function sample(kind = mode) {
    play(false)
    if (reduced.matches) get('[data-action=auto]').textContent = '再试一次'
    if (menu) menu.hidden = true
    fingers(34, 50, kind !== 0)
    if (kind === 0) move(x > 50 ? 25 : 70, 42)
    if (kind === 2) {
      list.style.transition = 'transform .55s ease-out'
      scroll(offset > 90 ? 0 : 155)
      later(() => { list.style.transition = '' }, 560)
    }
    if (kind === 1 || kind === 3) {
      tap(true)
      status(code ? '已发送 Tab · 补全代码' : '已打开右键菜单')
      later(() => tap(false), 1650)
    }
  }
  action('auto', () => {
    resume = !auto
    play(resume)
  })
  if (guide) {
    action('right', () => sample(1))
    action('scroll', () => sample(2))
  }
  const point = event => {
    const box = pad.getBoundingClientRect()
    return { a: clamp((event.clientX - box.left) / box.width * 100), b: clamp((event.clientY - box.top) / box.height * 100) }
  }
  pad.onpointerdown = event => {
    play(false)
    pad.setPointerCapture(event.pointerId)
    const p = point(event)
    if (!contacts.size) {
      start = { ...p, time: performance.now() }
      velocity = 0
      completed = false
      tap(false)
      if (list) list.style.transition = ''
      fingers(p.a, p.b)
    }
    contacts.set(event.pointerId, p)
    if (!mode) move(p.a, p.b)
    if (mode === 2 && event.pointerType === 'touch' && (p.a < 18 || p.a > 82)) start.edge = true
    if (contacts.size === 2) {
      second.hidden = false
      position(second, p.a, p.b)
      if (mode === 1 || (code && p.a > start.a && performance.now() - start.time >= 200)) completed = true
    }
    if (event.pointerType !== 'touch') {
      if (mode === 1 || (code && p.a > 50)) completed = true
      if (mode === 2) start.edge = true
    }
  }
  pad.onpointermove = event => {
    const prev = contacts.get(event.pointerId)
    if (!prev) return
    const p = point(event)
    contacts.set(event.pointerId, p)
    if (mode === 0) move(p.a, p.b)
    else position(event.pointerId === contacts.keys().next().value ? first : second, p.a, p.b)
    if (mode === 2 && (start.edge || contacts.size === 2)) {
      velocity = (prev.b - p.b) * (contacts.size === 2 ? 1.5 : 3)
      scroll(offset + velocity)
    }
  }
  pad.onpointerup = pad.onpointercancel = event => {
    contacts.delete(event.pointerId)
    if (completed && event.type === 'pointerup') {
      completed = false
      sample()
    }
    if (contacts.size) return
    if (event.type === 'pointercancel') completed = false
    if (mode === 2 && velocity) loop(() => {
      scroll(offset + velocity)
      velocity *= .89
      return Math.abs(velocity) > .2
    })
    if (resume && !auto && !reduced.matches) later(() => play(true), 2600)
  }
  pad.onkeydown = event => {
    if (!event.key.startsWith('Arrow')) return
    event.preventDefault()
    if (mode) return sample()
    play(false)
    move(x + (event.key === 'ArrowLeft' ? -10 : event.key === 'ArrowRight' ? 10 : 0),
      y + (event.key === 'ArrowUp' ? -10 : event.key === 'ArrowDown' ? 10 : 0))
  }
  pad.onclick = event => { if (!event.detail) sample() }
  if (pointer) move(x, y)
  play(true)
}

function caret({ scene, get, action, status, loop, stop }) {
  const line = 'Hello YunPad Mac'
  scene({
    title: '把光标移到字间', copy: '单指逐字微调，双指按词跳转。试着切换步长，看插入点落在哪里。',
    mac: `<div class="editor">文本编辑<pre>${line}<i></i></pre></div>`,
    phone: '光标' + button('单指 →', 'char') + button('双指 →', 'word'),
    message: '自动演示 · 单指逐字移动'
  })
  let index = 0
  function advance(word) {
    index = word ? [6, 13, line.length].find(n => n > index) ?? 0 : (index + 1) % (line.length + 1)
    get('pre i').style.left = index + 'ch'
    status(word ? '双指 · 按词跳转' : '单指 · 逐字移动')
  }
  action('char', () => { stop(); advance(false) })
  action('word', () => { stop(); advance(true) })
  let last = 0
  loop(time => {
    const tick = Math.floor(time / 620)
    if (tick !== last) advance(tick % 8 >= 4)
    last = tick
  })
}

function focusDemo(ctx, story = false, aiming = false) {
  const { scene, get, action, status } = ctx
  const arrows = ['↑', '←', '确认', '→', '↓']
  scene({
    title: story ? '像电视遥控器一样点按钮' : '让蓝框替你瞄准',
    copy: story ? '从沙发上看，小指针很容易滑过「允许」。切到焦点模式，按一次 → 再按确认，两下就够了。' :
      '辅助功能会找到前台窗口里的控件。用方向键移动蓝框，按确认激活选项，也能一步直达输入框。',
    mac: `<div class="sheet target"><b>允许访问文件夹？</b>
      ${story ? '' : '<input aria-label="文件夹名称" value="演示文稿">'}
      <div><span>取消</span><span>允许</span></div><i></i></div>${aiming ? cursor : ''}`,
    phone: aiming ? '指针模式<br>移动到电视上的<br>「允许」并点击' :
      `<div class="dpad">${arrows.map((a, i) => button(a, i)).join('')}</div>`,
    controls: aiming ? '' : (!story ? button('一键输入框', 'input') : '') + button('退出焦点', 'exit'),
    message: aiming ? '在画面上移动并点击「允许」' : '已选中「取消」'
  })
  const targets = [...get('.target').querySelectorAll('span')]
  if (!story) targets.push(get('.target input'))
  const ring = get('.target i')
  let index = 0
  function highlight(next) {
    index = next
    const target = targets[index]
    const parent = target.offsetParent
    Object.assign(ring.style, {
      left: 100 * target.offsetLeft / parent.clientWidth + '%',
      top: target.offsetTop + 'px',
      width: 100 * target.offsetWidth / parent.clientWidth + '%',
      height: target.offsetHeight + 'px'
    })
    status(index === 2 ? '已选中输入框' : '已选中「' + target.textContent + '」')
  }
  if (aiming) {
    ring.hidden = true
    get('.desktop').onpointermove = event => {
      const rect = get('.desktop').getBoundingClientRect()
      position(get('.cursor'), 100 * (event.clientX - rect.left) / rect.width, 100 * (event.clientY - rect.top) / rect.height)
    }
    targets[1].tabIndex = 0
    targets[1].setAttribute('role', 'button')
    targets[1].onkeydown = event => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault()
        targets[1].click()
      }
    }
    targets[1].onclick = () => { targets[1].textContent = '已允许'; status('已命中「允许」') }
    return
  }
  highlight(0)
  function confirm() {
    if (index === 2) {
      targets[2].focus()
      status('输入框已聚焦 · 可以打字了')
    } else {
      status('已按下「' + targets[index].textContent + '」')
      targets[index].classList.toggle('hit')
    }
  }
  arrows.forEach((_, i) => action(i, () => {
    if (i === 2) return confirm()
    if (i === 0 && !story) highlight(2)
    else if (i === 1 || i === 4 && index === 2) highlight(0)
    else if (i === 3) highlight(1)
    else status('已到达边界')
  }))
  if (!story) {
    action('input', () => { highlight(2); confirm() })
    targets[2].onfocus = () => highlight(2)
  }
  action('exit', () => {
    if (!story) targets[2].onfocus = null
    ring.remove()
    get('.handset').innerHTML = logo + '焦点已关闭'
    get('.controls').innerHTML = button('进入焦点', 'enter')
    action('enter', () => focusDemo(ctx, story))
    status('监听已注销 · 0% 后台开销')
  })
}

function writing(ctx, story = false, old = false) {
  const { scene, get, action, later, status } = ctx
  const keys = ['Return', '⇧Return', '⌘Return']
  const voice = ['Mac 微信输入法 (F6)', 'iPhone 听写', 'iPhone 麦克风 (Core Audio Tap)']
  const wave = Array.from({ length: 19 }, (_, i) => `<i style="--delay:-${i * 137}ms;height:${8 + 26 * Math.sin(i * 2) ** 2}px"></i>`).join('')
  scene({
    title: story ? '一个回车键的取舍' : '说完，先看一眼',
    copy: story ? '以前「排队」和「回车」可能发出同一个键。现在直接显示键名，是否排队由 Codex 决定。' :
      '长按语音键可切换来源。试试在手机草稿里换行，点纸飞机仅粘贴，长按回车选择组合键。',
    mac: '<div class="editor"><b class="app">Codex · 首页设计</b><div class="received">等待输入…</div></div>',
    phone: old ? button('排队', 'queue') + button('回车', 'return') :
      (story ? '手机草稿' : button('Codex ⌄', 'app') + button('首页设计 ›', 'session')) +
      `<div class="wave">${wave}</div><div class="keybox">${button('Return', 'return')}${button('⌃', 'more')}
        <div class="combos" hidden>${keys.map((key, i) => button(key, i)).join('')}</div></div>`,
    controls: old ? '' : (story ? '' : `<select aria-label="语音来源">${voice.map(v => `<option>${v}</option>`).join('')}</select><small class="source"></small>`) +
      `<div class="draft"><textarea aria-label="手机草稿" rows="3" placeholder="输入多行草稿">调整首页间距\n保留蓝色按钮</textarea>
        <button class="primary" aria-label="纸飞机发送草稿"><svg width="20" height="20" viewBox="0 0 24 24"><path fill="currentColor" d="M1 11 23 1l-8 22-4-9 7-8-9 6Z"/></svg></button></div>`,
    message: old ? '点两个键，对比 Mac 收到的内容。' : '手机回车换行 · 长按 Return 选组合键'
  })
  const output = get('.received')
  function sendKey(key) {
    output.textContent = '⌨  ' + key
    status('Mac 收到 ' + key + ' · 具体行为由前台应用决定')
  }
  if (old) {
    action('queue', () => sendKey('Return'))
    action('return', () => sendKey('Return'))
    return
  }
  if (!story) {
    const select = get('select')
    select.onchange = () => {
      get('.source').textContent = [
        'Mac 收音，单按 F6 开关听写。',
        '在系统键盘听写，核对后只传文字。',
        '手机加密传音，Mac 听写。需 macOS 14.2+ 并配置微信输入法。'
      ][select.selectedIndex]
      get('.wave').style.color = ['#0053dc', '#087d78', '#6346c1'][select.selectedIndex]
    }
    select.onchange()
    let codex = true, other = false
    const session = action('session', () => { other = !other; update() })
    const app = action('app', () => { codex = !codex; update() })
    function update() {
      session.hidden = !codex
      app.textContent = codex ? 'Codex ⌄' : '备忘录 ⌄'
      const name = other ? '手势优化' : '首页设计'
      session.textContent = name + ' ›'
      get('.app').textContent = codex ? 'Codex · ' + name : '备忘录'
      output.textContent = '等待输入…'
    }
  }
  const draft = get('textarea')
  const plane = get('.draft button')
  let revision = 0, sending = false
  function enable() { plane.disabled = sending || !draft.value.trim() }
  draft.oninput = () => { revision++; enable() }
  plane.onclick = () => {
    const text = draft.value, sent = revision
    sending = true
    enable()
    plane.classList.add('flying')
    status('等待 Mac 确认粘贴…')
    later(() => {
      output.textContent = text
      status('已收到 .pasteResult · Mac 已执行粘贴')
      later(() => {
        if (sent === revision) draft.value = ''
        else status('已收到 .pasteResult · 已保留新编辑的草稿')
        plane.classList.remove('flying')
        sending = false
        enable()
      }, 750)
    }, 700)
  }
  const popup = get('.combos')
  const more = action('more', () => toggle(popup.hidden))
  more.setAttribute('aria-label', '回车组合键')
  function toggle(open) {
    popup.hidden = !open
    more.setAttribute('aria-expanded', open)
  }
  let cancelHold, held
  const key = action('return', event => {
    if (!held || !event.detail) sendKey('Return')
    held = false
  })
  key.oncontextmenu = e => e.preventDefault()
  key.onpointerdown = () => {
    held = false
    cancelHold = later(() => { held = true; toggle(true) }, 420)
  }
  key.onpointerup = key.onpointercancel = key.onpointerleave = () => cancelHold?.()
  keys.forEach((name, i) => action(i, () => { toggle(false); sendKey(name) }))
}

function viewing(ctx, story = false) {
  const { scene, get, action, status } = ctx
  const windowView = '<div class="landscape"><b>湖畔日落</b><i></i></div>'
  scene({
    title: story ? '按需看屏，关闭零开销' : '把一个窗口带走',
    copy: (story ? '离桌时，只想看一眼进度。打开看屏才建立独立视频通道，退出就释放资源。' :
      '先在 Mac 授予屏幕录制权限。开启后点手机里的画面，或截屏定格、点选标注位置。') +
      ' V1 密钥经明文控制通道交换，请仅在可信网络使用。',
    mac: windowView, phone: '', linked: false,
    controls: button('开启看屏', 'view', 'primary') + (story ?
      '<ol class="steps"><li>待机 0%</li><li>单窗口采集 · 硬件 H.264<br>AES-256-GCM 加密</li><li>退出即销毁端口与内存</li></ol>' : button('截屏标注', 'freeze')),
    message: ''
  })
  let active = false, frozen = false
  const toggle = action('view', () => render(!active))
  const freeze = !story && action('freeze', () => {
    frozen = !frozen
    get('.mirror').classList.toggle('frozen', frozen)
    if (!frozen) {
      const marker = get('.desktop i')
      get('.mirror i').style.cssText = marker.style.cssText
    }
    freeze.textContent = frozen ? '恢复看屏' : '截屏标注'
    status(frozen ? '已暂停看屏 · 轻点定格画面标注' : '单窗口 · AES-256-GCM · H.264')
  })
  function render(on) {
    const ended = active && !on
    active = on
    frozen = false
    toggle.textContent = on ? '关闭看屏' : '开启看屏'
    toggle.setAttribute('aria-pressed', on)
    get('.theater').classList.toggle('linked', on)
    get('.signal').textContent = on ? '独立视频通道' : '视频通道关闭'
    get('.menubar span').innerHTML = on ? eye + button('一键停止', 'stop') : '云板'
    get('.handset').innerHTML = on ? '随身看屏<button class="mirror" aria-label="点控镜像窗口">' + windowView + '</button>' : logo + '看屏已关闭'
    if (story) get('.steps').querySelectorAll('li').forEach((li, i) => {
      li.className = i === (on ? 1 : ended ? 2 : 0) ? 'current' : ''
    })
    else {
      freeze.disabled = !on
      freeze.textContent = '截屏标注'
    }
    status(on ? '单窗口 · AES-256-GCM · H.264' : '关闭 · 零采集 / 零编码 / 零监听')
    const marker = get('.desktop i')
    marker.hidden = !on
    marker.style.cssText = ''
    get('.desktop').classList.toggle('streaming', on)
    if (!on) return
    action('stop', () => render(false))
    get('.mirror').onclick = event => {
      const rect = event.currentTarget.getBoundingClientRect()
      const x = event.detail ? 100 * (event.clientX - rect.left) / rect.width : 50
      const y = event.detail ? 100 * (event.clientY - rect.top) / rect.height : 50
      position(get('.mirror i'), x, y)
      if (!frozen) position(marker, x, y)
      status(frozen ? '已标注 · 原窗口未改变' : '已点按 Mac 窗口 · AES-256-GCM · H.264')
    }
  }
  render(false)
}

function sofa({ scene, action, get, status }) {
  scene({
    title: '从沙发上操作 Mac', copy: 'Mac 接上电视，看得清画面，却得起身找键盘。于是我们让电视继续显示画面，手机只传操作。',
    menu: '<span class="display-flow">Mac <i></i> 电视</span>', mac: '<div class="landscape"><b>HDMI / AirPlay</b>' + cursor + '</div>',
    phone: logo + '仅传控制指令' + button('移动指针', 'move'),
    message: 'iPhone · 0% 视频解码'
  })
  let right = false
  action('move', () => {
    right = !right
    position(get('.cursor'), right ? 78 : 22, right ? 33 : 65)
    status('电视指针已' + (right ? '右移' : '左移') + ' · 手机 0% 视频解码')
  })
}

function packets({ scene, action, get, status, later, stop }) {
  scene({
    title: '把滑动和点击分开', copy: '滑动发的是累计位移。丢掉中间一包，下一包就能补齐距离。点击和按键则要可靠地逐个送达。',
    mac: '<div class="sheet lanes"><b>UDP · 累计位移</b><i></i><b>TCP · 点击与按键</b><i></i></div>',
    phone: 'Mac 已收到<b class="distance">0 px</b>点击 ✓',
    controls: button('模拟丢包', 'loss', 'primary') + button('仅 TCP 回退', 'fallback'),
    message: '两条通道同时工作'
  })
  let fallback = false
  const loss = action('loss', () => {
    stop()
    get('.lanes').classList.remove('lost')
    get('.distance').textContent = '10 px'
    status('收到第一包 · 累计 10 px')
    later(() => {
      get('.lanes').classList.add('lost')
      status('20 px 包丢失 · 指针停在 10 px，点击仍送达')
    }, 650)
    later(() => {
      get('.lanes').classList.remove('lost')
      get('.distance').textContent = '30 px'
      status('收到累计 30 px · 补走 20 px，位移已追平')
    }, 1800)
  })
  const toggle = action('fallback', () => {
    stop()
    fallback = !fallback
    toggle.setAttribute('aria-pressed', fallback)
    loss.disabled = fallback
    get('.lanes').className = fallback ? 'sheet lanes fallback' : 'sheet lanes'
    get('.lanes b').textContent = fallback ? 'UDP · 已停用' : 'UDP · 累计位移'
    get('.lanes b:last-of-type').textContent = fallback ? 'TCP · 位移、点击与按键' : 'TCP · 点击与按键'
    get('.distance').textContent = '0 px'
    status(fallback ? 'UDP 不可用 · 所有操作经 TCP 传输' : '双通道已恢复')
  })
  toggle.setAttribute('aria-pressed', false)
}

const shows = {
  guide: [
    ['首次配对', pairing],
    ['触控三模式', ctx => playground(ctx, 0, true), ['指针', '光标', '焦点'], caret, focusDemo],
    ['语音与草稿', writing],
    ['看屏与截屏', viewing]
  ],
  notes: [
    ['沙发与电视', sofa],
    ['焦点导航', ctx => focusDemo(ctx, true, true), ['光标瞄准', '焦点四向跳框'], ctx => focusDemo(ctx, true)],
    ['传输通道', packets],
    ['回车键', ctx => writing(ctx, true, true), ['早期设计', '现在'], ctx => writing(ctx, true)],
    ['按需看屏', ctx => viewing(ctx, true)]
  ],
  demo: gestures.map((name, i) => [name, ctx => playground(ctx, i)])
}

function present(root, chapters) {
  root.innerHTML = '<div class="tabs" aria-label="选择演示"></div><div class="modes" aria-label="切换模式"></div><div class="exhibit"></div>'
  const ctx = mount(root.querySelector('.exhibit'))
  const modes = root.querySelector('.modes')
  selector(root.querySelector('.tabs'), chapters.map(chapter => chapter[0]), i => {
    const [, first, labels, ...others] = chapters[i]
    modes.hidden = !labels
    if (labels) selector(modes, labels, n => [first, ...others][n](ctx))
    else first(ctx)
  })
  return ctx.stop
}

document.querySelectorAll('[data-open]').forEach(trigger => {
  const dialog = document.getElementById(trigger.dataset.open)
  const root = dialog.querySelector('.showcase')
  let dispose
  trigger.onclick = () => {
    dialog.showModal()
    if (root) dispose = present(root, shows[dialog.id])
    dialog.scrollTop = 0
  }
  function dismiss() {
    if (dialog.classList.contains('closing')) return
    dispose?.()
    if (reduced.matches) return dialog.close()
    dialog.classList.add('closing')
    Promise.allSettled(dialog.getAnimations().map(animation => animation.finished)).then(() => dialog.close())
  }
  dialog.onclose = () => {
    dispose?.()
    dialog.classList.remove('closing')
    root?.replaceChildren()
  }
  dialog.oncancel = event => { event.preventDefault(); dismiss() }
  dialog.querySelector('.close').onclick = dismiss
  dialog.onclick = event => {
    if (event.target !== dialog) return
    const rect = dialog.getBoundingClientRect()
    if (event.clientX < rect.left || event.clientX > rect.right || event.clientY < rect.top || event.clientY > rect.bottom) dismiss()
  }
})
