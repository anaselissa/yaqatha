-- ============================================================================
-- يَقَظَة — الهجرة 21: ضياء في الخطوات (مهمة عملية، وخطوة ثقيلة)
-- • steps.task: هل يسأل ضياء «هل أتممت المهمة؟» قبل «أنهيت، التالي». null = تلقائي: التمرين نعم، وغيره لا
--   (قرار محمد، 17 ديسمبر). المحرر يغيّره من صفحة المسار، والملف بـ"task".
-- • steps.heavy: خطوة طويلة أو صعبة، فيشجّع ضياء أحيانًا. والملف بـ"heavy".
-- • يُنسخان مع الإصدار الجديد (create_draft_version) ومن «رفع محتوى» (import_fill_version).
-- • تعديلهما مسموح على الإصدار المنشور (ليسا من بنية الإصدار؛ steps_guard لا يمنعهما).
-- • إضافات واستبدال دالتين فقط، آمنة على الإنتاج.
-- ============================================================================

alter table public.steps add column task boolean, add column heavy boolean not null default false;
comment on column public.steps.task is 'ضياء يسأل «هل أتممت المهمة؟» قبل التالي. null = تلقائي (التمرين نعم)';
comment on column public.steps.heavy is 'خطوة طويلة أو صعبة: ضياء يشجّع أحيانًا';

create or replace function public.create_draft_version(p_path_id uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare src public.path_versions; nid uuid;
begin
  perform public.require_staff();
  select * into src from public.path_versions
   where path_id = p_path_id and status <> 'draft'
   order by version_no desc limit 1;
  if not found then
    raise exception 'no published version to copy from; create the first version directly' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.path_versions where path_id = p_path_id and status = 'draft') then
    raise exception 'a draft version already exists for this path' using errcode = '23505';
  end if;

  insert into public.path_versions (path_id, title, description, purpose, duration_days, level)
  values (p_path_id, src.title, src.description, src.purpose, src.duration_days, src.level)
  returning id into nid;

  insert into public.steps (version_id, step_key, position, type, title, instructions, task, heavy)
  select nid, step_key, position, type, title, instructions, task, heavy from public.steps where version_id = src.id;

  insert into public.step_materials (step_id, material_id, position)
  select sn.id, sm.material_id, sm.position
    from public.steps so
    join public.step_materials sm on sm.step_id = so.id
    join public.steps sn on sn.version_id = nid and sn.step_key = so.step_key
   where so.version_id = src.id;

  insert into public.exam_questions (step_id, position, prompt, options, correct_index, explanation, material_id, source_question_id)
  select sn.id, q.position, q.prompt, q.options, q.correct_index, q.explanation, q.material_id, q.source_question_id
    from public.steps so
    join public.exam_questions q on q.step_id = so.id
    join public.steps sn on sn.version_id = nid and sn.step_key = so.step_key
   where so.version_id = src.id;

  return nid;
end $$;


create or replace function public.import_fill_version(p_vid uuid, p_prev uuid, pth jsonb, slug_ text) returns jsonb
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
    if (s -> 'task') is not null and jsonb_typeof(s -> 'task') not in ('boolean', 'null') then
      raise exception 'المسار «%»: الخطوة %: "task" يجب أن تكون true أو false', slug_, k using errcode = 'P0001';
    end if;
    if (s -> 'heavy') is not null and jsonb_typeof(s -> 'heavy') not in ('boolean', 'null') then
      raise exception 'المسار «%»: الخطوة %: "heavy" يجب أن تكون true أو false', slug_, k using errcode = 'P0001';
    end if;
    insert into public.steps (version_id, step_key, position, type, title, instructions, task, heavy)
    values (p_vid, key_, k, (s ->> 'type')::public.step_type, btrim(s ->> 'title'), nullif(s ->> 'instructions', ''),
            case when jsonb_typeof(s -> 'task') = 'boolean' then (s ->> 'task')::boolean end,
            coalesce(case when jsonb_typeof(s -> 'heavy') = 'boolean' then (s ->> 'heavy')::boolean end, false))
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

