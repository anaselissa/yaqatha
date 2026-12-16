-- ============================================================================
-- يَقَظَة — الهجرة 20: «رفع محتوى» يحدّث مسارًا موجودًا
-- • مسار موجود: يصير له إصدار جديد مسودة من الملف (الخطوات والامتحان وبيانات الإصدار)، أو تُستبدل
--   مسودته الموجودة. الإصدار المنشور لا يُمسّ، ومن بدأ بإصدار قديم يبقى عليه كالمعتاد.
-- • الاحتياجات والمجال والأهداف المقترحة و«ما بعد المسار» على مستوى المسار، فتُحفظ مع المسودة
--   (path_version_pending) وتُطبَّق تلقائيًا عند نشرها. المسار الذي لم يُنشر قط تُطبَّق عليه فورًا.
-- • الخطوات التي يطابق عنوانها خطوة في الإصدار السابق تأخذ مفتاحها الثابت (step_key)، فينتقل تقدّم
--   من يرقّي تسجيله؛ وخطوة الامتحان تأخذ مفتاح الامتحان السابق.
-- • المواد المنشورة لا تُحدَّث إلا بخيار صريح (p_update_published)، لأن المواد بلا إصدارات وتعديلها
--   يظهر فورًا (كما في التعديل من اللوحة). أسئلة المادة تُعدَّل بالترتيب فتبقى إجابات المستخدمين.
-- • import_content صار له وسيط ثالث اختياري. إضافات واستبدال دوال فقط، آمنة على الإنتاج.
-- ============================================================================

-- ما ينتظر نشر الإصدار: بيانات المسار من الملف
create table public.path_version_pending (
  version_id uuid primary key references public.path_versions(id) on delete cascade,
  data       jsonb not null,
  created_at timestamptz not null default now()
);
revoke all on public.path_version_pending from anon, authenticated;
alter table public.path_version_pending enable row level security;
create policy path_version_pending_staff on public.path_version_pending for select to authenticated using ((select public.is_staff()));
grant select on public.path_version_pending to authenticated;

-- فحص بيانات المسار دون تطبيقها (الأخطاء تُوقف الرفع، والتنبيهات تُعاد)
create function public.import_check_path_meta(p_path uuid, d jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare w text[] := '{}'; t text; nx jsonb;
begin
  for t in select jsonb_array_elements_text(coalesce(d -> 'needs', '[]')) loop
    if not exists (select 1 from public.needs where slug = t) then raise exception 'المسار: احتياج غير معروف «%»', t using errcode = 'P0001'; end if;
  end loop;
  if nullif(d ->> 'domain', '') is not null and not exists (select 1 from public.domains where slug = d ->> 'domain') then
    raise exception 'المسار: مجال غير معروف «%»', d ->> 'domain' using errcode = 'P0001';
  end if;
  if (d ->> 'change_type') is not null and (d ->> 'change_type') not in (select unnest(enum_range(null::public.change_type))::text) then
    raise exception 'المسار: change_type غير معروف «%»', d ->> 'change_type' using errcode = 'P0001';
  end if;
  for nx in select * from jsonb_array_elements(coalesce(d -> 'next_paths', '[]')) loop
    if (nx ->> 'slug') is not null and not exists (select 1 from public.paths where slug = nx ->> 'slug') then
      w := w || format('المسار التالي «%s» غير موجود بعد: يُربط حين يُرفع', nx ->> 'slug');
    end if;
  end loop;
  w := w || 'الاحتياجات والأهداف المقترحة و«ما بعد المسار» من الملف تُطبَّق عند نشر الإصدار الجديد'::text;
  return to_jsonb(w);
end $$;

-- تطبيق بيانات المسار (يستبدل الموجود): عند الرفع لمسار لم يُنشر، أو عند نشر إصدار ينتظرها
create function public.import_apply_path_meta(p_path uuid, d jsonb) returns text[]
language plpgsql security definer set search_path = public as $$
declare w text[] := '{}'; t text; g jsonb; nx jsonb; i int := 0; nid uuid; did uuid;
begin
  perform public.import_check_path_meta(p_path, d);
  if nullif(d ->> 'change_type', '') is not null then
    update public.paths set change_type = (d ->> 'change_type')::public.change_type where id = p_path;
  end if;
  delete from public.path_needs where path_id = p_path;
  for t in select jsonb_array_elements_text(coalesce(d -> 'needs', '[]')) loop
    select id into nid from public.needs where slug = t;
    insert into public.path_needs (path_id, need_id) values (p_path, nid) on conflict do nothing;
  end loop;
  delete from public.path_domains where path_id = p_path;
  if nullif(d ->> 'domain', '') is not null then
    select id into did from public.domains where slug = d ->> 'domain';
    insert into public.path_domains (path_id, domain_id) values (p_path, did) on conflict do nothing;
  end if;
  delete from public.path_suggested_goals where path_id = p_path;
  for g in select * from jsonb_array_elements(coalesce(d -> 'suggested_goals', '[]')) loop
    if nullif(btrim(g ->> 'title'), '') is not null then
      i := i + 1;
      insert into public.path_suggested_goals (path_id, title, description, position) values (p_path, btrim(g ->> 'title'), nullif(g ->> 'description', ''), i);
    end if;
  end loop;
  delete from public.path_next where path_id = p_path;
  delete from public.pending_path_links where path_id = p_path;
  i := 0;
  for nx in select * from jsonb_array_elements(coalesce(d -> 'next_paths', '[]')) loop
    i := i + 1;
    t := nx ->> 'slug';
    if t is null then continue; end if;
    select id into nid from public.paths where slug = t;
    if nid is not null and nid <> p_path then
      insert into public.path_next (path_id, next_path_id, position, kind)
      values (p_path, nid, i, case when nx ->> 'kind' = 'next_level' then 'next_level' else 'related' end) on conflict do nothing;
    elsif nid is null then
      insert into public.pending_path_links (path_id, next_slug, kind)
      values (p_path, t, case when nx ->> 'kind' = 'next_level' then 'next_level' else 'related' end) on conflict do nothing;
      w := w || format('المسار التالي «%s» غير موجود بعد: يُربط حين يُرفع', t);
    end if;
  end loop;
  return w;
end $$;

-- خطوات الإصدار وامتحانه من الملف (الإصدار مسودة فارغة)
create function public.import_fill_version(p_vid uuid, p_prev uuid, pth jsonb, slug_ text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  w text[] := '{}'; s jsonb; q jsonb; t text; k int := 0; i int; sid uuid; mid uuid; key_ uuid; used uuid[] := '{}'; exq int := 0;
begin
  for s in select * from jsonb_array_elements(pth -> 'steps') loop
    k := k + 1;
    if (s ->> 'type') is null or (s ->> 'type') not in ('watch', 'read', 'guidance', 'exercise', 'reflection', 'review') then
      raise exception 'المسار «%»: نوع الخطوة % غير معروف «%»', slug_, k, coalesce(s ->> 'type', '') using errcode = 'P0001';
    end if;
    if nullif(btrim(s ->> 'title'), '') is null then raise exception 'المسار «%»: الخطوة % بلا عنوان', slug_, k using errcode = 'P0001'; end if;
    -- خطوة بالعنوان نفسه في الإصدار السابق: نفس المفتاح، فينتقل تقدّم من يرقّي
    key_ := null;
    if p_prev is not null then
      select step_key into key_ from public.steps
       where version_id = p_prev and type <> 'exam' and btrim(title) = btrim(s ->> 'title') and not (step_key = any(used))
       order by position limit 1;
    end if;
    key_ := coalesce(key_, gen_random_uuid());
    used := used || key_;
    insert into public.steps (version_id, step_key, position, type, title, instructions)
    values (p_vid, key_, k, (s ->> 'type')::public.step_type, btrim(s ->> 'title'), nullif(s ->> 'instructions', ''))
    returning id into sid;
    i := 0;
    for t in select jsonb_array_elements_text(coalesce(s -> 'materials', '[]')) loop
      i := i + 1;
      select id into mid from public.materials where slug = t;
      if mid is null then raise exception 'المسار «%»: الخطوة % تشير إلى مادة غير معرّفة «%»', slug_, k, t using errcode = 'P0001'; end if;
      insert into public.step_materials (step_id, material_id, position) values (sid, mid, i) on conflict do nothing;
    end loop;
  end loop;

  -- الامتحان آخر خطوة (بمفتاح امتحان الإصدار السابق إن وُجد)
  key_ := null;
  if p_prev is not null then select step_key into key_ from public.steps where version_id = p_prev and type = 'exam' limit 1; end if;
  insert into public.steps (version_id, step_key, position, type, title)
  values (p_vid, coalesce(key_, gen_random_uuid()), k + 1, 'exam'::public.step_type, 'الامتحان') returning id into sid;
  i := 0;
  for q in select * from jsonb_array_elements(pth -> 'exam_questions') loop
    i := i + 1;
    if jsonb_typeof(q -> 'options') <> 'array' or jsonb_array_length(q -> 'options') not between 2 and 5
       or (q ->> 'correct_index') is null or (q ->> 'correct_index')::int not between 0 and jsonb_array_length(q -> 'options') - 1
       or nullif(btrim(q ->> 'prompt'), '') is null then
      raise exception 'المسار «%»: سؤال الامتحان % غير صالح (2 إلى 5 خيارات، وcorrect_index يبدأ من 0)', slug_, i using errcode = 'P0001';
    end if;
    mid := null;
    if nullif(q ->> 'material', '') is not null then
      select id into mid from public.materials where slug = q ->> 'material';
      if mid is null then w := w || format('سؤال الامتحان %s: المادة «%s» غير موجودة، فلن يظهر رابط المراجعة', i, q ->> 'material'); end if;
    end if;
    insert into public.exam_questions (step_id, position, prompt, options, correct_index, explanation, material_id)
    values (sid, i, btrim(q ->> 'prompt'), q -> 'options', (q ->> 'correct_index')::int, nullif(q ->> 'explanation', ''), mid);
    exq := exq + 1;
  end loop;
  return jsonb_build_object('steps', k, 'exam_questions', exq, 'warnings', to_jsonb(w));
end $$;

-- عند نشر إصدار ينتظر بيانات مسار: تُطبَّق ثم تُحذف
create function public.path_version_apply_pending() returns trigger
language plpgsql security definer set search_path = public as $$
declare d jsonb;
begin
  select data into d from public.path_version_pending where version_id = new.id;
  if d is not null then
    perform public.import_apply_path_meta(new.path_id, d);
    delete from public.path_version_pending where version_id = new.id;
  end if;
  return null;
end $$;
create trigger path_versions_apply_pending after update of status on public.path_versions
  for each row when (new.status = 'published' and old.status is distinct from 'published')
  execute function public.path_version_apply_pending();

-- الاستيراد: يحل محل نسخة الهجرة 17
drop function public.import_content(jsonb, boolean);
drop function public.import_content_apply(jsonb);

create function public.import_content_apply(p jsonb, p_update_published boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  w text[] := '{}';
  m jsonb; s jsonb; q jsonb; g jsonb; nx jsonb;
  mid uuid; pid uuid; vid uuid; sid uuid; nid uuid; did uuid;
  st public.publish_status; slug_ text; t text; i int; k int;
  mats_new int := 0; mats_upd int := 0; mats_skip int := 0; qs int := 0; exq int := 0; nsteps int := 0;
  pth jsonb := p -> 'path'; ptitle text; plevel text; pmode text := 'new'; vno int; prev_v uuid; has_pub boolean; meta jsonb; fill jsonb; isdraft boolean;
  slug_re constant text := '^[a-z0-9]+(-[a-z0-9]+)*$';
begin
  if p ->> 'format' is distinct from 'yaqatha-content/1' then
    raise exception 'الصيغة غير معروفة: يجب أن يكون "format" هو "yaqatha-content/1"' using errcode = 'P0001';
  end if;
  if jsonb_typeof(coalesce(p -> 'materials', '[]')) <> 'array' then
    raise exception '"materials" يجب أن تكون قائمة' using errcode = 'P0001';
  end if;

  -- ---------- المواد ----------
  for m in select * from jsonb_array_elements(coalesce(p -> 'materials', '[]')) loop
    slug_ := m ->> 'slug';
    if slug_ is null or slug_ !~ slug_re or length(slug_) > 80 then
      raise exception 'مادة بمعرّف غير صالح: «%» (حروف إنجليزية صغيرة وأرقام وشرطة)', coalesce(slug_, '؟') using errcode = 'P0001';
    end if;
    if nullif(btrim(m ->> 'title'), '') is null then raise exception 'المادة «%» بلا عنوان', slug_ using errcode = 'P0001'; end if;
    if (m ->> 'type') is null or (m ->> 'type') not in (select unnest(enum_range(null::public.material_type))::text) then
      raise exception 'المادة «%»: نوع غير معروف «%»', slug_, coalesce(m ->> 'type', '') using errcode = 'P0001';
    end if;
    if (m ->> 'nature') is not null and (m ->> 'nature') not in ('original_source', 'yaqatha_summary') then
      raise exception 'المادة «%»: nature غير معروفة «%»', slug_, m ->> 'nature' using errcode = 'P0001';
    end if;

    select id, status into mid, st from public.materials where slug = slug_;
    if mid is not null and st <> 'draft' and not p_update_published then
      mats_skip := mats_skip + 1;
      w := w || format('المادة «%s» منشورة: لم تُحدَّث. لتحديثها اختر «حدّث المواد المنشورة أيضًا»، أو عدّلها من اللوحة', slug_);
      continue;
    end if;
    if mid is null then
      insert into public.materials (slug, title, description, type, body, url, source_title, source_url, author, nature, status)
      values (slug_, btrim(m ->> 'title'), nullif(m ->> 'description', ''), (m ->> 'type')::public.material_type, nullif(m ->> 'body', ''),
              nullif(m ->> 'url', ''), nullif(m ->> 'source_title', ''), nullif(m ->> 'source_url', ''), nullif(m ->> 'author', ''),
              coalesce(nullif(m ->> 'nature', ''), 'yaqatha_summary')::public.content_nature, 'draft')
      returning id into mid;
      mats_new := mats_new + 1;
    else
      update public.materials set title = btrim(m ->> 'title'), description = nullif(m ->> 'description', ''), type = (m ->> 'type')::public.material_type,
             body = nullif(m ->> 'body', ''), url = nullif(m ->> 'url', ''), source_title = nullif(m ->> 'source_title', ''),
             source_url = nullif(m ->> 'source_url', ''), author = nullif(m ->> 'author', ''),
             nature = coalesce(nullif(m ->> 'nature', ''), 'yaqatha_summary')::public.content_nature
       where id = mid;
      delete from public.material_needs where material_id = mid;
      delete from public.material_domains where material_id = mid;
      mats_upd := mats_upd + 1;
      w := w || case when st = 'draft' then format('المادة «%s» كانت مسودة: حُدّثت', slug_)
                     else format('المادة «%s» منشورة: حُدّثت، والتعديل ظاهر فورًا لمن يقرأها', slug_) end;
    end if;

    for t in select jsonb_array_elements_text(coalesce(m -> 'needs', '[]')) loop
      select id into nid from public.needs where slug = t;
      if nid is null then raise exception 'المادة «%»: احتياج غير معروف «%»', slug_, t using errcode = 'P0001'; end if;
      insert into public.material_needs (material_id, need_id) values (mid, nid) on conflict do nothing;
    end loop;
    if nullif(m ->> 'domain', '') is not null then
      select id into did from public.domains where slug = m ->> 'domain';
      if did is null then raise exception 'المادة «%»: مجال غير معروف «%»', slug_, m ->> 'domain' using errcode = 'P0001'; end if;
      insert into public.material_domains (material_id, domain_id) values (mid, did) on conflict do nothing;
    end if;

    i := 0;
    for q in select * from jsonb_array_elements(coalesce(m -> 'questions', '[]')) loop
      i := i + 1;
      if jsonb_typeof(q -> 'options') <> 'array' or jsonb_array_length(q -> 'options') not between 2 and 5
         or (q ->> 'correct_index') is null or (q ->> 'correct_index')::int not between 0 and jsonb_array_length(q -> 'options') - 1
         or nullif(btrim(q ->> 'prompt'), '') is null then
        raise exception 'المادة «%»: السؤال % غير صالح (2 إلى 5 خيارات، وcorrect_index يبدأ من 0)', slug_, i using errcode = 'P0001';
      end if;
      -- بالترتيب: السؤال الموجود في الموضع نفسه يُعدَّل (فتبقى إجابات المستخدمين ونقاطهم)، والجديد يُضاف
      update public.material_questions set prompt = btrim(q ->> 'prompt'), options = q -> 'options',
             correct_index = (q ->> 'correct_index')::int, explanation = nullif(q ->> 'explanation', '')
       where id = (select id from public.material_questions where material_id = mid and position = i order by created_at limit 1);
      if not found then
        insert into public.material_questions (material_id, position, prompt, options, correct_index, explanation)
        values (mid, i, btrim(q ->> 'prompt'), q -> 'options', (q ->> 'correct_index')::int, nullif(q ->> 'explanation', ''));
      end if;
      qs := qs + 1;
    end loop;
    -- أسئلة زائدة عن الملف: تُحذف إلا إن أجاب عليها أحد
    delete from public.material_questions mq where mq.material_id = mid and mq.position > i
       and not exists (select 1 from public.quiz_attempts a where a.question_id = mq.id);
    if exists (select 1 from public.material_questions where material_id = mid and position > i) then
      w := w || format('المادة «%s»: أسئلة قديمة أجاب عليها مستخدمون ليست في الملف، فبقيت (احذفها من اللوحة إن لزم)', slug_);
    end if;

    if nullif(m ->> 'review_note', '') is not null then
      update public.content_review set internal_note = left(m ->> 'review_note', 2000), review_status = 'experimental'
       where entity_type = 'material' and entity_id = mid;
    end if;
  end loop;

  -- ---------- المسار ----------
  if pth is not null and jsonb_typeof(pth) = 'object' then
    slug_ := pth ->> 'slug';
    if slug_ is null or slug_ !~ slug_re or length(slug_) > 80 then
      raise exception 'مسار بمعرّف غير صالح: «%»', coalesce(slug_, '؟') using errcode = 'P0001';
    end if;
    ptitle := nullif(btrim(pth ->> 'title'), '');
    if ptitle is null then raise exception 'المسار «%» بلا عنوان', slug_ using errcode = 'P0001'; end if;
    plevel := pth ->> 'level';
    if plevel is null or plevel not in ('intro', 'basic', 'advanced') then
      raise exception 'المسار «%»: المستوى مطلوب (intro أو basic أو advanced)', slug_ using errcode = 'P0001';
    end if;
    if (pth ->> 'change_type') is not null and (pth ->> 'change_type') not in (select unnest(enum_range(null::public.change_type))::text) then
      raise exception 'المسار «%»: change_type غير معروف «%»', slug_, pth ->> 'change_type' using errcode = 'P0001';
    end if;
    if jsonb_typeof(pth -> 'exam_questions') is distinct from 'array' or jsonb_array_length(pth -> 'exam_questions') not between 5 and 10 then
      raise exception 'المسار «%»: الامتحان يحتاج من 5 إلى 10 أسئلة (exam_questions)، والموجود %', slug_,
        coalesce(jsonb_array_length(case when jsonb_typeof(pth -> 'exam_questions') = 'array' then pth -> 'exam_questions' end), 0) using errcode = 'P0001';
    end if;
    if jsonb_typeof(pth -> 'steps') is distinct from 'array' or jsonb_array_length(pth -> 'steps') = 0 then
      raise exception 'المسار «%» بلا خطوات', slug_ using errcode = 'P0001';
    end if;

    select id into pid from public.paths where slug = slug_;
    meta := jsonb_build_object('change_type', pth -> 'change_type', 'needs', coalesce(pth -> 'needs', '[]'), 'domain', pth -> 'domain',
                               'suggested_goals', coalesce(pth -> 'suggested_goals', '[]'), 'next_paths', coalesce(pth -> 'next_paths', '[]'));
    if pid is null then
      -- مسار جديد: الإصدار الأول مسودة
      insert into public.paths (slug, change_type, status) values (slug_, nullif(pth ->> 'change_type', '')::public.change_type, 'draft')
      returning id into pid;
      insert into public.path_versions (path_id, title, description, purpose, duration_days, level, changelog)
      values (pid, ptitle, nullif(pth ->> 'description', ''), nullif(pth ->> 'purpose', ''),
              nullif(pth ->> 'duration_days', '')::int, plevel::public.path_level, nullif(pth ->> 'changelog', ''))
      returning id into vid;
      vno := 1;
    else
      -- مسار موجود: إصدار جديد مسودة (أو تُستبدل المسودة الموجودة). المنشور لا يُمسّ.
      select v.id, v.version_no into vid, vno from public.path_versions v where v.path_id = pid and v.status = 'draft' limit 1;
      select v.id into prev_v from public.path_versions v where v.path_id = pid and v.status <> 'draft' order by v.version_no desc limit 1;
      if vid is not null then
        pmode := 'replace_draft';
        delete from public.steps where version_id = vid;
        update public.path_versions set title = ptitle, description = nullif(pth ->> 'description', ''), purpose = nullif(pth ->> 'purpose', ''),
               duration_days = nullif(pth ->> 'duration_days', '')::int, level = plevel::public.path_level,
               changelog = coalesce(nullif(pth ->> 'changelog', ''), changelog)
         where id = vid;
        w := w || format('المسار «%s» موجود وفيه إصدار مسودة (الإصدار %s): استُبدل محتواه بالملف. المنشور لم يُمسّ', slug_, vno);
      else
        pmode := 'new_version';
        insert into public.path_versions (path_id, title, description, purpose, duration_days, level, changelog)
        values (pid, ptitle, nullif(pth ->> 'description', ''), nullif(pth ->> 'purpose', ''),
                nullif(pth ->> 'duration_days', '')::int, plevel::public.path_level, nullif(pth ->> 'changelog', ''))
        returning id, version_no into vid, vno;
        w := w || format('المسار «%s» موجود: صار له إصدار جديد مسودة (الإصدار %s). المنشور لم يُمسّ حتى تنشر الجديد', slug_, vno);
      end if;
    end if;

    fill := public.import_fill_version(vid, prev_v, pth, slug_);
    nsteps := (fill ->> 'steps')::int;
    exq := (fill ->> 'exam_questions')::int;
    w := w || array(select jsonb_array_elements_text(fill -> 'warnings'));

    -- الاحتياجات والمجال والأهداف و«ما بعد المسار» على مستوى المسار: تُطبَّق فورًا إن لم يُنشر المسار قط،
    -- وإلا تُحفظ مع الإصدار المسودة وتُطبَّق عند نشره (فلا يتغيّر المنشور قبل ذلك)
    select exists (select 1 from public.path_versions where path_id = pid and status <> 'draft') into has_pub;
    if has_pub then
      insert into public.path_version_pending (version_id, data) values (vid, meta)
      on conflict (version_id) do update set data = excluded.data, created_at = now();
      w := w || array(select jsonb_array_elements_text(public.import_check_path_meta(pid, meta)));
    else
      w := w || public.import_apply_path_meta(pid, meta);
    end if;

    -- روابط معلّقة كانت تنتظر هذا المسار
    insert into public.path_next (path_id, next_path_id, position, kind)
    select l.path_id, pid, 100, l.kind from public.pending_path_links l where l.next_slug = slug_
    on conflict do nothing;
    delete from public.pending_path_links where next_slug = slug_;

    if nullif(pth ->> 'review_note', '') is not null then
      update public.content_review set internal_note = left(pth ->> 'review_note', 2000), review_status = 'experimental'
       where entity_type = 'path' and entity_id = pid;
    end if;
  end if;

  return jsonb_build_object(
    'path', case when ptitle is null then null else jsonb_build_object('id', pid, 'slug', pth ->> 'slug', 'title', ptitle, 'level', plevel, 'steps', nsteps,
                                                                        'mode', pmode, 'version_no', vno, 'version_id', vid) end,
    'materials_new', mats_new, 'materials_updated', mats_upd, 'materials_skipped', mats_skip,
    'questions', qs, 'exam_questions', exq,
    'warnings', to_jsonb(w));
end $$;

-- الواجهة: فحص (الافتراضي) أو رفع؛ p_update_published يحدّث المواد المنشورة أيضًا
create function public.import_content(p jsonb, p_dry_run boolean default true, p_update_published boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.require_staff();
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'الملف ليس JSON صالحًا' using errcode = 'P0001'; end if;
  if not p_dry_run then
    return public.import_content_apply(p, coalesce(p_update_published, false)) || jsonb_build_object('dry_run', false);
  end if;
  begin
    r := public.import_content_apply(p, coalesce(p_update_published, false));
    raise exception 'dry run' using errcode = 'YQ001';
  exception when sqlstate 'YQ001' then
    return r || jsonb_build_object('dry_run', true);
  end;
end $$;

revoke execute on function public.import_content_apply(jsonb, boolean), public.import_content(jsonb, boolean, boolean),
  public.import_fill_version(uuid, uuid, jsonb, text), public.import_apply_path_meta(uuid, jsonb), public.import_check_path_meta(uuid, jsonb),
  public.path_version_apply_pending() from public, anon, authenticated;
grant execute on function public.import_content(jsonb, boolean, boolean) to authenticated;
