// «ضياء»: العرض الحيّ، وتلميحات أول مرة، والاحتفال، وزر الإظهار. هاتف 390px. تتطلب: dev/stack.sh وdev/serve.sh.
// الاستخدام: node --test --test-concurrency=1 tests/diyaa.e2e.mjs
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { chromium } from 'playwright-core';

const BASE = 'http://localhost:4321';
const CHROME = ['/opt/pw-browsers/chromium-1243/chrome-linux64/chrome', '/usr/bin/google-chrome'].find(existsSync);
const run = Date.now().toString(36);
let browser;

// الاختبار الآلي لا يرى ضياء افتراضيًا؛ هذا المفتاح يطلبه صراحة
const ctx = async (opts = {}) => {
  const c = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: 'ar', ...opts });
  await c.addInitScript(() => localStorage.setItem('yq-dy-test', '1'));
  return c;
};

before(async () => { browser = await chromium.launch({ executablePath: CHROME, args: ['--no-sandbox'] }); });
after(async () => { await browser.close(); });

test('زائر جديد: الترحيب ثم ثلاث محطات على الواجهة الحقيقية، ولا يتكرر', async () => {
  const c = await ctx();
  const p = await c.newPage();
  await p.goto(BASE + '/');
  const dlg = p.getByRole('dialog');
  await dlg.getByRole('heading', { name: 'أهلًا، أنا ضياء' }).waitFor();
  await dlg.getByRole('button', { name: 'عرّفني' }).click();

  const hole = p.locator('.dy-hole');
  const centerOf = async (loc) => { const b = await loc.boundingBox(); return [b.x + b.width / 2, b.y + b.height / 2]; };
  const near = async (target) => {
    await p.waitForTimeout(600);
    const [hx, hy] = await centerOf(hole), [tx, ty] = await centerOf(target);
    assert.ok(Math.abs(hx - tx) < 4 && Math.abs(hy - ty) < 4, `الضوء على العنصر (${hx},${hy}) ≠ (${tx},${ty})`);
  };

  await assert.doesNotReject(dlg.getByText('من هنا تبدأ').waitFor());
  assert.match(await dlg.locator('.dy-count').innerText(), /2 من 4/);
  await near(p.locator('[data-tour=start]'));
  // الفقاعة لا تغطي العنصر المضاء
  const sb = await p.locator('.dy-stage').boundingBox(), hb = await hole.boundingBox();
  assert.ok(sb.y >= hb.y + hb.height || sb.y + sb.height <= hb.y, 'الفقاعة فوق العنصر المضاء');

  await dlg.getByRole('button', { name: 'التالي' }).click();
  await dlg.getByText('هنا مساراتك').waitFor();
  await near(p.locator('.tabbar a[href="/journey"]'));
  await p.keyboard.press('Enter'); // التركيز على «التالي»
  await dlg.getByText('تتصفحها بلا حساب').waitFor();
  await near(p.locator('.tabbar a[href="/discover"]'));
  await dlg.getByRole('button', { name: 'لنبدأ' }).click();
  await dlg.waitFor({ state: 'detached' });
  assert.equal(await p.evaluate(() => document.documentElement.classList.contains('dy-lock')), false);

  await p.reload();
  await p.waitForTimeout(1200);
  assert.equal(await p.locator('.dy-tour').count(), 0, 'العرض لا يتكرر');
  await c.close();
});

test('«لاحقًا» و Esc يغلقان، و«أعد مشاهدة التعريف» يعيده', async () => {
  const c = await ctx();
  const p = await c.newPage();
  await p.goto(BASE + '/');
  await p.getByRole('button', { name: 'لاحقًا' }).click();
  await p.locator('.dy-tour').waitFor({ state: 'detached' });
  await p.goto(BASE + '/account');
  await p.getByRole('link', { name: 'أعد مشاهدة التعريف بيقظة' }).click();
  await p.getByRole('button', { name: 'عرّفني' }).waitFor();
  assert.equal(new URL(p.url()).search, '', 'يُزال ?tour=1 من العنوان');
  await p.keyboard.press('Escape');
  await p.locator('.dy-tour').waitFor({ state: 'detached' });
  await c.close();
});

test('بلا علامة الاختبار لا يظهر العرض (أدوات آلية)، ولا يكسر الاختبارات الأخرى', async () => {
  const c = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const p = await c.newPage();
  await p.goto(BASE + '/');
  await p.waitForTimeout(1200);
  assert.equal(await p.locator('.dy-tour').count(), 0);
  await c.close();
});

test('مسجَّل: ضياء يوضّح أول خطوة مرة واحدة، والإطفاء من الإعدادات يخفي ضياء', async () => {
  const c = await ctx();
  await c.addCookies([{ name: 'mock_user', value: `dy-${run}@y.test`, domain: 'localhost', path: '/' }]);
  const p = await c.newPage();
  await p.goto(`${BASE}/login?next=%2F`);
  await p.getByRole('button', { name: 'المتابعة عبر Google' }).click();
  await p.waitForURL((u) => u.pathname === '/');
  // العرض يعمل للمسجَّل الجديد أيضًا؛ نتخطاه
  await p.getByRole('button', { name: 'لاحقًا' }).click();

  // يبدأ مسارًا من «اكتشف»
  await p.goto(BASE + '/paths');
  await p.locator('a[href^="/paths/"]').first().click();
  await Promise.all([p.waitForNavigation(), p.getByRole('button', { name: 'ابدأ هذا المسار' }).click()]);
  await p.goto(BASE + '/journey');
  await p.locator('a[href^="/journey/paths/"]').first().click();
  await p.locator('a[href*="/steps/"]').first().click();
  const st = p.locator('[data-dy-tip=step]');
  await st.waitFor();
  assert.match(await st.innerText(), /أنهيت، التالي/);
  await st.getByRole('button', { name: 'إغلاق كلام ضياء' }).click();
  assert.equal(await st.count(), 0);
  await p.reload();
  assert.equal(await p.locator('[data-dy-tip=step]').isVisible(), false, 'لا يعود');

  await p.goto(BASE + '/journey/settings');
  const sw = p.getByRole('switch', { name: 'إظهار ضياء' });
  assert.equal(await sw.getAttribute('aria-checked'), 'true');
  await sw.click();
  assert.equal(await sw.getAttribute('aria-checked'), 'false');
  assert.equal(await p.evaluate(() => document.documentElement.dataset.dy), 'off');
  await p.goto(BASE + '/?tour=0');
  await p.waitForTimeout(1200);
  assert.equal(await p.locator('.dy-tour').count(), 0);
  await c.close();
});

test('مهمة عملية: ضياء يسأل «هل أتممت المهمة؟»، و«ليس بعد» يبقيها، و«نعم» يسجّلها. وخطوة ثقيلة يشجّع فيها. وتواريخ المسار', async () => {
  const { execFileSync } = await import('node:child_process');
  const sql = (q) => execFileSync('su', ['postgres', '-c', 'psql -d yaqatha_dev -At'], { input: q }).toString().trim();
  const slug = 'dev-anger-7days';
  sql(`update steps s set heavy = true from paths_current pc where s.version_id = pc.version_id and pc.slug = '${slug}' and s.position = 2`);
  const c = await ctx();
  await c.addInitScript(() => { localStorage.setItem('yq-dy-tour', 'seen'); localStorage.setItem('yq-dy-tip-step', '1'); localStorage.setItem('yq-dy-heavy-force', '1'); });
  const email = `dy-task-${run}@y.test`;
  await c.addCookies([{ name: 'mock_user', value: email, domain: 'localhost', path: '/' }]);
  const p = await c.newPage();
  // قبل البدء: متى ينتهي إن بدأ اليوم
  await p.goto(`${BASE}/login?next=%2Fpaths%2F${slug}`);
  await p.getByRole('button', { name: 'المتابعة عبر Google' }).click();
  await p.waitForURL((u) => u.pathname === `/paths/${slug}`);
  await p.getByText('إن بدأت اليوم، تنتهي متوقّعًا').waitFor();
  await Promise.all([p.waitForNavigation(), p.getByRole('button', { name: 'ابدأ هذا المسار' }).click()]);
  // بعد البدء: اليوم 1 من 7 والنهاية المتوقعة
  const head = await p.locator('main').innerText();
  assert.match(head, /اليوم 1 من 7/);
  assert.match(head, /بدأت .* · تنتهي متوقّعًا /);
  const enr = new URL(p.url()).pathname.split('/')[3];
  const stepId = (pos) => sql(`select s.id from enrollments e join steps s on s.version_id = e.version_id where e.id = '${enr}' and s.position = ${pos}`);

  // خطوة ثقيلة: ضياء يشجّع بجملة من «عبارات التشجيع»
  await p.goto(`${BASE}/journey/paths/${enr}/steps/${stepId(2)}`);
  const hv = p.locator('[data-dy-tip=heavy]');
  await hv.waitFor();
  assert.match(await hv.innerText(), /خذها على مهل/);

  // مهمة عملية (تمرين)
  await p.goto(`${BASE}/journey/paths/${enr}/steps/${stepId(3)}`);
  await p.getByRole('button', { name: 'أنهيت، التالي' }).click();
  const sheet = p.getByRole('dialog');
  await sheet.getByText('هل أتممت المهمة؟').waitFor();
  await sheet.getByRole('button', { name: 'ليس بعد' }).click();
  await sheet.getByText('لا بأس، خذ وقتك.').waitFor();
  await sheet.getByRole('button', { name: 'حسنًا' }).click();
  await sheet.waitFor({ state: 'detached' });
  assert.equal(sql(`select state from enrollment_steps where enrollment_id = '${enr}' and step_id = '${stepId(3)}'`), 'in_progress', '«ليس بعد» تبقيها');
  await p.getByRole('button', { name: 'أنهيت، التالي' }).click();
  await Promise.all([p.waitForURL(/done=1/), sheet.getByRole('button', { name: 'نعم، أتممتها' }).click()]);
  assert.equal(sql(`select state from enrollment_steps where enrollment_id = '${enr}' and step_id = '${stepId(3)}'`), 'completed');

  // خطوة غير عملية (سؤال للتفكير): بلا سؤال
  await p.goto(`${BASE}/journey/paths/${enr}/steps/${stepId(4)}`);
  await Promise.all([p.waitForURL(/done=1/), p.getByRole('button', { name: 'أنهيت، التالي' }).click()]);
  await c.close();
});
