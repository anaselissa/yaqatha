// «ضياء»: العرض الحيّ لأول زيارة، وتلميحات أول مرة، وزر الإظهار في الإعدادات.
// كل شيء على الجهاز (localStorage)، فلا حاجة لحساب ولا هجرة، ويعمل مع الصفحات المخبَّأة.
import { DIYAA, type DiyaaMood } from '../lib/diyaa';

const K = { off: 'yq-dy', tour: 'yq-dy-tour', tip: 'yq-dy-tip-' };
const get = (k: string) => { try { return localStorage.getItem(k); } catch { return null; } };
const set = (k: string, v: string | null) => { try { v === null ? localStorage.removeItem(k) : localStorage.setItem(k, v); } catch { /* تخزين ممنوع */ } };

const enabled = () => get(K.off) !== 'off';
// أدوات الاختبار الآلي (navigator.webdriver) لا ترى ضياء إلا إذا طلبه الاختبار صراحة
const automated = () => navigator.webdriver && get('yq-dy-test') !== '1';

// ---------- الإعدادات ----------
function setupToggle() {
  const b = document.querySelector<HTMLButtonElement>('[data-dy-toggle]');
  if (!b) return;
  const paint = () => {
    const on = enabled();
    b.setAttribute('aria-checked', String(on));
    const st = document.querySelector<HTMLElement>('[data-dy-state]');
    if (st) st.textContent = on ? 'ظاهر' : 'مخفي';
  };
  paint();
  b.addEventListener('click', () => {
    const on = !enabled();
    set(K.off, on ? null : 'off');
    if (on) delete document.documentElement.dataset.dy; else document.documentElement.dataset.dy = 'off';
    paint();
  });
  document.querySelectorAll<HTMLAnchorElement>('[data-dy-replay]').forEach((a) =>
    a.addEventListener('click', () => { set(K.tour, null); set(K.off, null); delete document.documentElement.dataset.dy; }));
}

// ---------- تلميحات أول مرة، وتشجيع الخطوة الثقيلة ----------
const today = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Amman' }).format(new Date());
function setupTips() {
  if (!enabled() || automated()) return;
  let shown = false;
  document.querySelectorAll<HTMLElement>('[data-dy-tip]').forEach((tip) => {
    const id = tip.dataset.dyTip!;
    if (shown) return; // ضياء يقول شيئًا واحدًا في الشاشة
    if (id === 'heavy') {
      // أحيانًا فقط، ومرة في اليوم على الأكثر، حتى لا يصير مملًّا
      const forced = get('yq-dy-test') === '1' && get('yq-dy-heavy-force') === '1';
      if (!forced && (get(K.tip + 'heavy-day') === today() || Math.random() < 0.4)) return;
      set(K.tip + 'heavy-day', today());
    } else {
      const key = K.tip + id;
      if (get(key)) return;
      set(key, '1'); // تظهر مرة واحدة حتى لو لم تُغلق
    }
    tip.hidden = false;
    shown = true;
    tip.querySelector('[data-dy-close]')?.addEventListener('click', () => tip.remove());
  });
}

// ---------- «هل أتممت المهمة؟» قبل «أنهيت، التالي» في المهمة العملية ----------
function setupConfirm() {
  if (automated()) return;
  document.querySelectorAll<HTMLFormElement>('form[data-dy-confirm]').forEach((form) => {
    let ok = false;
    form.addEventListener('submit', (ev) => {
      if (ok) return;
      ev.preventDefault();
      openConfirm(form.dataset.dyConfirm ?? '', () => { ok = true; form.requestSubmit(); });
    });
  });
}

function openConfirm(title: string, yes: () => void) {
  if (document.querySelector('.dy-sheet-wrap')) return;
  const back = document.activeElement as HTMLElement | null;
  const wrap = h('div', 'dy-sheet-wrap');
  const sheet = h('div', 'dy-sheet');
  sheet.setAttribute('role', 'dialog');
  sheet.setAttribute('aria-modal', 'true');
  sheet.setAttribute('aria-labelledby', 'dy-q');
  const row = h('div', 'dy-say');
  const bub = h('div', 'dy-bub');
  const q = h('p', 'dy-q', 'هل أتممت المهمة؟'); q.id = 'dy-q';
  const sub = h('p', 'dy-sub', title);
  bub.append(q, sub);
  const m = h('span', 'dy'); m.style.setProperty('--dy-size', '84px'); m.innerHTML = DIYAA.think;
  row.append(bub, m);
  const yesB = h('button', 'btn btn-primary btn-block', 'نعم، أتممتها'); yesB.type = 'button';
  const noB = h('button', 'btn btn-ghost btn-block', 'ليس بعد'); noB.type = 'button';
  sheet.append(row, yesB, noB);
  wrap.append(sheet);
  document.body.append(wrap);
  document.documentElement.classList.add('dy-lock');
  const close = () => { wrap.remove(); document.documentElement.classList.remove('dy-lock'); document.removeEventListener('keydown', keys, true); back?.focus?.(); };
  const keys = (e: KeyboardEvent) => {
    if (e.key === 'Escape') { e.preventDefault(); close(); return; }
    if (e.key !== 'Tab') return;
    const f = [...sheet.querySelectorAll<HTMLElement>('button')];
    const i = f.indexOf(document.activeElement as HTMLElement);
    if (e.shiftKey && i <= 0) { e.preventDefault(); f[f.length - 1].focus(); }
    else if (!e.shiftKey && i === f.length - 1) { e.preventDefault(); f[0].focus(); }
  };
  document.addEventListener('keydown', keys, true);
  wrap.addEventListener('click', (e) => { if (e.target === wrap) close(); });
  yesB.onclick = () => { yesB.disabled = true; close(); yes(); };
  noB.onclick = () => {
    // «ليس بعد»: تبقى الخطوة «بدأتها»، وضياء يطمئنه
    q.textContent = 'لا بأس، خذ وقتك.';
    sub.textContent = 'حين تُتمّها ارجع واضغط «أنهيت، التالي».';
    m.innerHTML = DIYAA.calm;
    yesB.remove();
    noB.textContent = 'حسنًا';
    noB.className = 'btn btn-primary btn-block';
    noB.onclick = close;
    noB.focus();
  };
  yesB.focus();
}

// ---------- العرض الحيّ ----------
interface Stop { el: HTMLElement; text: string; mood: DiyaaMood }

const visible = (el: Element | null): el is HTMLElement => {
  if (!el) return false;
  const r = el.getBoundingClientRect();
  return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden';
};

function stops(signedIn: boolean): Stop[] {
  const out: Stop[] = [];
  const start = document.querySelector<HTMLElement>('[data-tour=start]');
  if (visible(start)) out.push({ el: start, mood: 'explain', text: start.dataset.tourText || 'من هنا تبدأ: أسئلة قصيرة عن حاجتك، ثم نقترح لك مسارًا يناسبك.' });
  const journey = document.querySelector<HTMLElement>('.tabbar a[href="/journey"]');
  if (visible(journey)) out.push({ el: journey, mood: 'explain', text: 'هنا مساراتك وخطوة اليوم. كل يوم خطوة قصيرة، وفي آخر الطريق امتحان قصير.' });
  const discover = document.querySelector<HTMLElement>('.tabbar a[href="/discover"]');
  if (visible(discover)) out.push({ el: discover, mood: 'cheer', text: signedIn ? 'وهنا كل المسارات والمواد. جاهز؟' : 'وهنا كل المسارات والمواد، تتصفحها بلا حساب. جاهز؟' });
  return out;
}

function h<T extends keyof HTMLElementTagNameMap>(tag: T, cls: string, text?: string) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  return e;
}

function runTour(forced: boolean) {
  if (document.querySelector('.dy-tour')) return;
  const signedIn = !!document.querySelector('[data-signed-in]');
  const list = stops(signedIn);
  if (!list.length) return;
  set(K.tour, 'seen'); // «لاحقًا» و«تخطّي» يعنيان: لا يتكرر، ويُعاد من الإعدادات
  const total = list.length + 1;
  const back = document.activeElement as HTMLElement | null;

  const root = h('div', 'dy-tour');
  root.setAttribute('role', 'dialog');
  root.setAttribute('aria-modal', 'true');
  root.setAttribute('aria-labelledby', 'dy-t');
  root.setAttribute('aria-describedby', 'dy-p');
  document.documentElement.classList.add('dy-lock');
  document.body.append(root);

  const close = () => {
    root.remove();
    document.documentElement.classList.remove('dy-lock');
    removeEventListener('resize', place);
    document.removeEventListener('keydown', keys, true);
    back?.focus?.();
  };
  const keys = (e: KeyboardEvent) => {
    if (e.key === 'Escape') { e.preventDefault(); close(); return; }
    if (e.key !== 'Tab') return;
    const f = [...root.querySelectorAll<HTMLElement>('button')];
    if (!f.length) return;
    const i = f.indexOf(document.activeElement as HTMLElement);
    if (e.shiftKey && i <= 0) { e.preventDefault(); f[f.length - 1].focus(); }
    else if (!e.shiftKey && i === f.length - 1) { e.preventDefault(); f[0].focus(); }
  };
  document.addEventListener('keydown', keys, true);

  // المحطة الأولى: الترحيب
  const welcome = h('div', 'dy-welcome');
  const wm = h('span', 'dy dy-big'); wm.innerHTML = DIYAA.welcome;
  const wt = h('h2', '', 'أهلًا، أنا ضياء'); wt.id = 'dy-t';
  const wp = h('p', '', 'دقيقة واحدة وأعرّفك على يقظة؟'); wp.id = 'dy-p';
  const go = h('button', 'btn btn-primary btn-block', 'عرّفني'); go.type = 'button';
  const later = h('button', 'link-quiet', 'لاحقًا'); later.type = 'button';
  welcome.append(wm, wt, wp, go, later);
  root.append(welcome);
  later.onclick = close;
  go.focus();

  // المحطات: فتحة ضوء على العنصر الحقيقي، وضياء مع فقاعة يتنقل إليها
  let i = -1;
  const hole = h('div', 'dy-hole');
  const stage = h('div', 'dy-stage');
  const mascot = h('span', 'dy dy-mini');
  const bubble = h('div', 'dy-bubble');
  const text = h('p', ''); text.id = 'dy-p2'; text.setAttribute('aria-live', 'polite');
  const foot = h('div', 'dy-foot');
  const meta = h('span', 'dy-meta');
  const skip = h('button', 'dy-skip', 'تخطّي'); skip.type = 'button';
  const next = h('button', 'btn btn-primary btn-sm', 'التالي'); next.type = 'button';
  meta.append(skip);
  const count = h('span', 'dy-count');
  meta.prepend(count);
  foot.append(meta, next);
  bubble.append(text, foot);
  stage.append(bubble, mascot);
  const label = h('h2', 'sr-only', 'التعريف بيقظة'); label.id = 'dy-t2';

  function place() {
    if (i < 0) return;
    const r = list[i].el.getBoundingClientRect();
    const pad = 6;
    const radius = parseFloat(getComputedStyle(list[i].el).borderRadius) || 12;
    Object.assign(hole.style, { top: `${r.top - pad}px`, left: `${r.left - pad}px`, width: `${r.width + pad * 2}px`, height: `${r.height + pad * 2}px`, borderRadius: `${radius + pad}px` });
    const sh = stage.offsetHeight, vh = innerHeight, gap = 16;
    const below = vh - r.bottom - pad - gap >= sh + 8;
    const top = below ? r.bottom + pad + gap : Math.max(8, r.top - pad - gap - sh);
    stage.style.top = `${top}px`;
  }
  skip.onclick = close;
  next.onclick = () => (i === list.length - 1 ? close() : show(i + 1));

  function show(n: number) {
    const first = i < 0;
    i = n;
    const s = list[i];
    if (first) {
      welcome.remove();
      root.setAttribute('aria-labelledby', 'dy-t2');
      root.setAttribute('aria-describedby', 'dy-p2');
      root.append(label, hole, stage);
    }
    // العنصر داخل الشاشة قبل إضاءته (أزرار الشريط السفلي ظاهرة دائمًا)
    if (!s.el.closest('.tabbar')) s.el.scrollIntoView({ block: 'center', behavior: 'instant' as ScrollBehavior });
    mascot.innerHTML = DIYAA[s.mood];
    mascot.classList.remove('dy-hop'); void mascot.offsetWidth; mascot.classList.add('dy-hop');
    text.textContent = s.text;
    count.textContent = `${i + 2} من ${total} · `;
    next.textContent = i === list.length - 1 ? 'لنبدأ' : 'التالي';
    place();
    next.focus();
  }
  go.onclick = () => show(0);
  addEventListener('resize', place);
  if (forced) history.replaceState(null, '', location.pathname + location.hash);
}

function setupTour() {
  const forced = new URLSearchParams(location.search).get('tour') === '1';
  if (location.pathname !== '/') return;
  if (!forced && (!enabled() || get(K.tour) || automated())) return;
  // بعد اكتمال الرسم والخطوط، حتى تكون أماكن العناصر صحيحة
  const start = () => setTimeout(() => runTour(forced), forced ? 150 : 700);
  if (document.readyState === 'complete') start(); else addEventListener('load', start, { once: true });
}

setupToggle();
setupTips();
setupConfirm();
setupTour();
