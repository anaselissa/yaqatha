// المسار المنتهي يُعلَّم في كل مكان، ولا يقترحه الموقع. هاتف 390px. تتطلب: dev/stack.sh وdev/serve.sh.
// الاستخدام: node --test --test-concurrency=1 tests/done.e2e.mjs
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { chromium } from 'playwright-core';

const BASE = 'http://localhost:4321';
const sql = (q) => execFileSync('su', ['postgres', '-c', 'psql -d yaqatha_dev -At'], { input: q }).toString().trim();
const CHROME = ['/opt/pw-browsers/chromium-1243/chrome-linux64/chrome', '/usr/bin/google-chrome'].find(existsSync);
const user = `done-${Date.now().toString(36)}@y.test`;
let browser, p, slug, title;

before(async () => {
  browser = await chromium.launch({ executablePath: CHROME, args: ['--no-sandbox'] });
  const c = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: 'ar' });
  await c.addCookies([{ name: 'mock_user', value: user, domain: 'localhost', path: '/' }]);
  p = await c.newPage();
  // مسار منشور بخطوات وبلا امتحان (حارس الامتحان يمنع إكماله من القاعدة مباشرة)
  [slug, title] = sql(`select pc.slug || '|' || pc.title from paths_current pc
    where exists (select 1 from steps s where s.version_id = pc.version_id)
      and not exists (select 1 from steps s where s.version_id = pc.version_id and s.type = 'exam')
    order by pc.slug limit 1`).split('|');
  await p.goto(`${BASE}/login?next=%2Fpaths%2F${slug}`);
  await p.getByRole('button', { name: 'المتابعة عبر Google' }).click();
  await p.waitForURL((u) => u.pathname === `/paths/${slug}`);
  await Promise.all([p.waitForNavigation(), p.getByRole('button', { name: 'ابدأ هذا المسار' }).click()]);
  sql(`insert into enrollment_steps (enrollment_id, version_id, step_id, state)
       select e.id, e.version_id, s.id, 'completed' from enrollments e join auth.users u on u.id = e.user_id join steps s on s.version_id = e.version_id
       where u.email = '${user}' on conflict (enrollment_id, step_id) do update set state = 'completed';`);
});
after(async () => { await browser.close(); });

test('قائمة المسارات: «أنهيته» وخط على العنوان، وينزل آخر القائمة', async () => {
  await p.goto(`${BASE}/paths`);
  const card = p.locator(`a.path-card[href="/paths/${slug}"]`);
  await card.locator('.done-badge').waitFor();
  assert.equal(await card.locator('.done-badge').innerText(), '✓ أنهيته');
  assert.equal(await card.locator('h3').evaluate((e) => getComputedStyle(e).textDecorationLine), 'line-through');
  const hrefs = await p.locator('.grid a.path-card').evaluateAll((as) => as.map((a) => a.getAttribute('href')));
  if (hrefs.length > 1) assert.equal(hrefs.at(-1), `/paths/${slug}`, 'المنتهي آخر القائمة');
});

test('صفحة المسار: «أنهيت هذا المسار» بدل «ابدأ»', async () => {
  await p.goto(`${BASE}/paths/${slug}`);
  await p.getByText('أنهيت هذا المسار').waitFor();
  assert.equal(await p.getByRole('button', { name: 'ابدأ هذا المسار' }).count(), 0);
  await p.getByRole('link', { name: 'راجع مسارك' }).waitFor();
});

test('«من أين أبدأ»: لا يقترح المسار المنتهي', async () => {
  const opts = sql(`select o.id from onboarding_options o join path_needs pn on pn.need_id = o.need_id join paths pa on pa.id = pn.path_id where pa.slug = '${slug}' and o.weight > 0 limit 1`);
  if (!opts) return; // المسار غير مربوط بحاجة في بيانات التجربة
  for (let alt = 0; alt < 4; alt++) {
    await p.goto(`${BASE}/start/result?o=${opts}&alt=${alt}`);
    const h = p.locator('#pick-h');
    if (await h.count()) assert.notEqual((await h.innerText()).trim(), title);
  }
});

test('زائر بلا حساب: لا علامات', async () => {
  const c = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const v = await c.newPage();
  await v.goto(`${BASE}/paths`);
  await v.waitForTimeout(800);
  assert.equal(await v.locator('.done-badge').count(), 0);
  await c.close();
});
