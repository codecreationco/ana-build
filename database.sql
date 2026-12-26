-- =====================================================================
-- قاعدة بيانات تطبيق المصاريف (Supabase / Postgres 15+)
-- ينلصق كامل في SQL Editor ويتشغّل مرة وحدة. وإذا انعاد تشغيله ما يمسح شي.
-- =====================================================================

-- ---------- ١. الجداول ----------

-- صاحب التطبيق: hash مفتاح التلفون (سطر واحد بس)
create table if not exists public.owner (
  id int primary key default 1 check (id = 1),
  key_hash text not null,
  created_at timestamptz not null default now()
);

-- الإعدادات. الكلمات (words_*) تعابير regex تتغير بدون تعديل أي دالة
create table if not exists public.settings (
  key text primary key,
  value text,
  note text
);

create table if not exists public.accounts (
  last4 text primary key,
  name text not null,
  type text not null default 'main' check (type in ('main','savings','card','loan','other'))
);

create table if not exists public.categories (
  id bigserial primary key,
  name text not null unique,
  color text,
  icon text,                                   -- اسم رمز SF Symbols
  monthly_limit numeric(12,3),                 -- null = بدون حد
  sort int not null default 0,
  active boolean not null default true
);

-- مصادر الدخل: المعاش، بدل السكن، علاوة...
create table if not exists public.incomes (
  id bigserial primary key,
  name text not null unique,
  expected numeric(12,3),                      -- المبلغ المتوقع
  match text,                                  -- regex تطلع في رسالة الإيداع
  amount_min numeric(12,3),
  amount_max numeric(12,3),
  in_budget boolean not null default true,     -- داخل ميزانية الشهر؟
  starts_month boolean not null default false, -- نزوله يبدأ شهر مالي جديد؟ (المعاش عادة)
  sort int not null default 0,
  active boolean not null default true
);

-- الالتزامات: قرض، إيجار، تلفون، اشتراكات...
create table if not exists public.commitments (
  id bigserial primary key,
  name text not null unique,
  amount numeric(12,3) not null default 0,
  day int check (day between 1 and 31),
  freq text not null default 'monthly' check (freq in ('monthly','yearly')),
  due_month int check (due_month between 1 and 12),
  match text,                                  -- regex تطلع في رسالة الخصم
  sort int not null default 0,
  active boolean not null default true
);

create table if not exists public.tx (
  id bigserial primary key,
  at timestamptz not null default now(),
  dir text not null check (dir in ('in','out')),
  kind text not null check (kind in ('expense','income','transfer','card_payment','refund','unknown','ignored')),
  amount numeric(12,3),
  approx boolean not null default false,
  currency_original text,
  amount_original numeric(12,3),
  account text,
  merchant text,
  category_id bigint references public.categories(id) on delete set null,
  commitment_id bigint references public.commitments(id) on delete set null,
  income_id bigint references public.incomes(id) on delete set null,
  in_budget boolean not null default true,
  details text,
  balance numeric(14,3),
  raw text,
  raw_hash text,
  source text not null default 'sms' check (source in ('sms','manual')),
  pair_id bigint references public.tx(id) on delete set null,
  classified_by text,                          -- rule / app / null
  created_at timestamptz not null default now()
);
create index if not exists tx_at on public.tx (at desc);
create index if not exists tx_hash on public.tx (raw_hash);

-- اللي تعلمه التطبيق: كلمة في الرسالة ← تصنيف
create table if not exists public.rules (
  id bigserial primary key,
  pattern text not null unique,                -- نص عادي (مو regex)
  category_id bigint references public.categories(id) on delete cascade,
  commitment_id bigint references public.commitments(id) on delete cascade,
  income_id bigint references public.incomes(id) on delete cascade,
  kind text check (kind in ('expense','income','transfer','card_payment','refund','ignored')),
  in_budget boolean,
  created_at timestamptz not null default now()
);

-- طرق استخراج اسم المحل: regex والمجموعة الأولى هي الاسم. كل بنك له سطره
create table if not exists public.merchant_patterns (
  id bigserial primary key,
  pattern text not null unique,
  sort int not null default 0,
  note text
);

-- الرسائل اللي وصلت وما انسجلت، وليش (نص رموز التحقق والمرفوضة ما ينحفظ)
create table if not exists public.skipped (
  id bigserial primary key,
  at timestamptz not null default now(),
  why text,
  raw text
);

-- ---------- ٢. القفل ----------
-- RLS مفعّل بدون أي policy: ماكو أحد يقرا الجداول مباشرة، والتطبيق يمر بالدوال بس
do $$
declare t text;
begin
  foreach t in array array['owner','settings','accounts','categories','incomes','commitments','tx','rules','merchant_patterns','skipped'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- ---------- ٣. القيم الأولية ----------
insert into public.settings (key, value, note) values
  ('currency', 'KWD', 'العملة الأساسية (ISO)'),
  ('tz', 'Asia/Kuwait', 'المنطقة الزمنية'),
  ('month_day', '25', 'بداية الشهر المالي إذا ما فيه معاش مسجل'),
  ('budget', null, 'مصروف ثابت للشهر. فاضي = الدخل ناقص الالتزامات'),
  ('fx_USD', '0.308', 'سعر الدولار بالعملة الأساسية. أي عملة ثانية: fx_EUR وهكذا'),
  ('fx_fee_pct', '0', 'نسبة البنك على العملات الأجنبية'),
  ('words_ignore', 'رفض|مرفوض|لم تتم|غير ناجح|declin|unsuccessful|failed|رمز التحقق|كلمة السر|كلمة المرور|رمز سري|\mOTP\M|one[- ]?time|passcode|verification code', 'رسائل ما تنسجل'),
  ('words_out', 'خصم|سحب|شراء|دفع|مشتريات|purchase|debited|spent|withdr|\mpaid\M|payment of|\mPOS\M|deducted', 'فلوس طالعة'),
  ('words_in', 'إيداع|ايداع|إضافة|اضافة|أضيف|اضيف|استلام|وارد|credited|deposit|received', 'فلوس داخلة'),
  ('words_refund', 'استرجاع|استرداد|إرجاع|ارجاع|عكس عملية|refund|revers', 'استرجاع'),
  ('words_card_payment', 'سداد البطاق|سداد بطاق|تسديد البطاق|card payment|credit card bill', 'سداد بطاقة الائتمان'),
  ('words_after_merchant', '\s(?:on|dated|using|from|with|card|via|ref)\M|\s(?:بمبلغ|بتاريخ|بقيمة|في تاريخ|باستخدام|من حساب|من بطاق|برقم|رقم)|\.\s|\.$|,|،', 'اللي بعدها مو من اسم المحل'),
  ('words_balance', 'رصيد|الرصيد|المتاح|balance|\mavail|\mbal\M', 'اللي بعدها رصيد مو مبلغ')
on conflict (key) do nothing;

-- النمط يحدد وين يبدأ اسم المحل (المجموعة الأولى)، وwords_after_merchant يحدد وين ينتهي
insert into public.merchant_patterns (pattern, sort, note) values
  ('^\S+\s+(?:[A-Z]{3}\s*)?[0-9][0-9,.]*\s*(?:د\.ك\.?|KWD|KD|USD|EUR|GBP|SAR|AED)?\s+(.+)\s+من\s+(?:حساب|بطاق)', 10, 'خصم KWD 2.600 COFFEE SHOP من حسابك 1234'),
  ('(?:حسابك|بطاقتك|بطاقة)\s*(?:رقم)?\s*[*xX.]*[0-9]{4}\s+(?:في|لدى|عند)\s+(.+)', 20, 'خصم 10.99 USD من بطاقتك 1234 في STORE .'),
  ('(?:لدى|عند)\s+(.+)', 30, 'شراء لدى STORE بمبلغ ...'),
  ('لخدمة\s+(.+)', 40, 'خصم 7.000 د.ك من حسابك 1234 لخدمة ومض.'),
  ('(?:\mat|@)\s+(.+)', 50, 'Purchase of KD 5.000 at STORE on 12/12'),
  ('من\s+(?!حساب|بطاق|خلال)(.+)\s+(?:إلى|الى)\s+حساب', 60, 'استرجاع KWD 4.000 من STORE الى حسابك 1234'),
  ('(?:إلى|الى)\s+(?!حسابك|حساب رقم|بطاق)(.+)', 70, 'تحويل 25.000 من حسابك إلى محمد')
on conflict (pattern) do nothing;

-- ---------- ٤. دوال داخلية ----------
create or replace function public._set(p_key text) returns text
language sql stable security definer set search_path = public as $$ select nullif(value, '') from settings where key = p_key $$;

create or replace function public._key_ok(p_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from owner where key_hash = encode(sha256(convert_to(coalesce(p_key, ''), 'UTF8')), 'hex'))
$$;

create or replace function public._cur(s text) returns text
language sql immutable set search_path = public as $$
  select case
    when s in ('د.ك','د.ك.','دينار','KD','K.D.') then 'KWD'
    when s in ('ر.س','ر.س.','ريال','SR') then 'SAR'
    when s in ('د.إ','د.إ.','درهم','DHS','Dhs') then 'AED'
    when s in ('د.ب','د.ب.','BD') then 'BHD'
    when s in ('ر.ق','ر.ق.','QR') then 'QAR'
    when s in ('ر.ع','ر.ع.','RO') then 'OMR'
    when s = '$' then 'USD' when s = '€' then 'EUR' when s = '£' then 'GBP'
    else upper(s) end
$$;

-- يقرا نص الرسالة ويرجع الحقول. {"ignore":true} = ما تنسجل
create or replace function public._parse(p_text text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  cur_re constant text := 'KWD|K\.D\.|KD|SAR|SR|AED|DHS|Dhs|BHD|BD|QAR|QR|OMR|RO|USD|EUR|GBP|TRY|EGP|INR|JPY|CHF|JOD|IQD|\$|€|£|د\.ك\.?|ر\.س\.?|د\.إ\.?|د\.ب\.?|ر\.ق\.?|ر\.ع\.?|دينار|ريال|درهم';
  num_re constant text := '[0-9][0-9,]*(?:\.[0-9]+)?';
  t text; body text; balp text; home text := coalesce(_set('currency'), 'KWD');
  v_dir text; v_kind text := 'unknown'; v_amt numeric; v_cur text; v_orig numeric; v_ocur text; v_approx boolean := false;
  v_acc text; v_bal numeric; v_merch text; v_cat bigint; v_com bigint; v_inc bigint; v_bud boolean := true; v_by text;
  m text[]; m2 text[]; p1 int; p2 int; po int; pi int; r record; rate numeric; refund boolean := false;
begin
  -- أرقام عربية ← إنجليزية، ومسافات موحدة، وعلامات الاتجاه المخفية تنشال
  t := translate(coalesce(p_text, ''), '٠١٢٣٤٥٦٧٨٩٫٬۰۱۲۳۴۵۶۷۸۹', '0123456789.,0123456789');
  t := regexp_replace(t, '[' || chr(8206) || chr(8207) || chr(8234) || '-' || chr(8238) || chr(8294) || '-' || chr(8297) || ']', '', 'g');
  t := btrim(regexp_replace(t, '[\s' || chr(160) || ']+', ' ', 'g'));
  if t = '' then return jsonb_build_object('ignore', true, 'why', 'فاضية'); end if;
  if t ~* _set('words_ignore') then return jsonb_build_object('ignore', true, 'why', 'مرفوضة أو رمز تحقق'); end if;
  -- أي رقم طويل (بطاقة أو حساب كامل) يبقى منه آخر ٤ بس
  t := regexp_replace(t, '[0-9]{4,}([0-9]{4})(?![0-9.])', '****\1', 'g');

  -- الرصيد ينفصل عن باقي الرسالة عشان ما ينحسب مبلغ
  p1 := regexp_instr(t, _set('words_balance'), 1, 1, 0, 'i');
  if p1 > 1 then body := btrim(left(t, p1 - 1)); balp := substr(t, p1); else body := t; end if;
  if balp is not null then
    m := regexp_match(balp, '(' || num_re || ')');
    if m is not null then v_bal := replace(m[1], ',', '')::numeric; end if;
  end if;

  -- المبلغ: عملة ثم رقم، أو رقم ثم عملة. ناخذ اللي يجي أول
  p1 := nullif(regexp_instr(body, '(?:' || cur_re || ')\s*' || num_re), 0);
  p2 := nullif(regexp_instr(body, num_re || '\s*(?:' || cur_re || ')'), 0);
  if p1 is not null and (p2 is null or p1 <= p2) then
    m := regexp_match(substr(body, p1), '^(' || cur_re || ')\s*(' || num_re || ')');
    v_cur := _cur(m[1]); v_amt := replace(m[2], ',', '')::numeric;
  elsif p2 is not null then
    m := regexp_match(substr(body, p2), '^(' || num_re || ')\s*(' || cur_re || ')');
    v_cur := _cur(m[2]); v_amt := replace(m[1], ',', '')::numeric;
  else
    return jsonb_build_object('ignore', true, 'why', 'بدون مبلغ', 'raw', t);
  end if;

  -- طالعة ولا داخلة: أول كلمة تطلع في الرسالة
  refund := body ~* _set('words_refund');
  po := nullif(regexp_instr(body, _set('words_out'), 1, 1, 0, 'i'), 0);
  pi := nullif(regexp_instr(body, _set('words_in'), 1, 1, 0, 'i'), 0);
  v_dir := case
    when refund then 'in'
    when po is not null and (pi is null or po <= pi) then 'out'
    when pi is not null then 'in'
    when body ~* 'من حساب|من بطاق|from your|from a/c' then 'out'
    when body ~* '(?:إلى|الى|في|ل)\s*حساب|to your' then 'in'
    else 'out' end;

  -- الحساب أو البطاقة: آخر ٤ أرقام
  m := regexp_match(body, '[0-9]{4,6}[*xX]{2,}([0-9]{4})(?![0-9])');
  if m is null then m := regexp_match(body, '(?:حساب|بطاق|card|account|acct|a/c)[^0-9]{0,25}?([0-9]{4})(?![0-9.,])', 'i'); end if;
  if m is null then m := regexp_match(body, '(?:\*+|[xX]{2,}|ending(?: in| with)?\s*)([0-9]{4})(?![0-9])', 'i'); end if;
  if m is not null then v_acc := m[1]; end if;

  -- اسم المحل
  if v_dir = 'out' or refund then
    for r in select pattern from merchant_patterns order by sort, id loop
      m2 := regexp_match(body, r.pattern, 'i');
      if m2 is not null then
        v_merch := regexp_replace(btrim(m2[1]) || ' ', '(?:' || _set('words_after_merchant') || ').*$', '', 'i');
        v_merch := btrim(regexp_replace(v_merch, '^(TAP|POS)\s*-\s*', '', 'i'), ' .-،');
        exit when v_merch !~ '^[0-9*.,/\s]*$' and v_merch !~* ('^(' || cur_re || ')$');
        v_merch := null;
      end if;
    end loop;
  end if;

  -- عملة أجنبية: المبلغ بالعملة الأساسية تقريبي
  if v_cur <> home then
    v_orig := v_amt; v_ocur := v_cur; v_approx := true;
    rate := _set('fx_' || v_cur)::numeric;
    v_amt := case when rate is null then null
                  else round(v_orig * rate * (1 + coalesce(_set('fx_fee_pct')::numeric, 0) / 100), 3) end;
  end if;

  -- النوع المبدئي
  if body ~* _set('words_card_payment') then v_kind := 'card_payment';
  elsif refund then v_kind := 'refund';
  elsif v_dir = 'out' and v_merch is not null then v_kind := 'expense';
  end if;

  -- اللي تعلمه التطبيق أول، بعده مصادر الدخل والالتزامات
  select * into r from rules x where position(lower(x.pattern) in lower(t)) > 0
     and (refund or x.kind is null or x.kind in ('transfer','card_payment','ignored') or (v_dir = 'in') = (x.kind in ('income','refund')))
   order by length(x.pattern) desc, x.id limit 1;
  if found then
    v_cat := r.category_id; v_com := r.commitment_id; v_inc := r.income_id; v_by := 'rule';
    v_kind := case when refund and coalesce(r.kind, 'expense') = 'expense' then 'refund' end;   -- استرجاع من محل نعرفه: نفس القسم
    v_kind := coalesce(v_kind, r.kind, case when v_com is not null then 'expense' when v_inc is not null then 'income'
                                    when v_cat is not null then 'expense' else 'unknown' end);
    v_bud := coalesce(r.in_budget, v_bud);
  elsif v_kind = 'unknown' and v_dir = 'in' then
    select * into r from incomes i where i.active
       and (i.match is not null or i.amount_min is not null or i.amount_max is not null)
       and (i.match is null or t ~* i.match)
       and (i.amount_min is null or v_amt >= i.amount_min) and (i.amount_max is null or v_amt <= i.amount_max)
     order by i.sort, i.id limit 1;
    if found then v_inc := r.id; v_kind := 'income'; v_bud := r.in_budget; v_by := 'rule'; end if;
  elsif v_dir = 'out' and v_kind in ('unknown','expense') then
    select * into r from commitments c where c.active and c.match is not null and t ~* c.match order by c.sort, c.id limit 1;
    if found then v_com := r.id; v_kind := 'expense'; v_by := 'rule'; end if;
  end if;

  return jsonb_build_object('dir', v_dir, 'kind', v_kind, 'amount', v_amt, 'approx', v_approx,
    'currency_original', v_ocur, 'amount_original', v_orig, 'account', v_acc, 'merchant', v_merch,
    'category_id', v_cat, 'commitment_id', v_com, 'income_id', v_inc, 'in_budget', v_bud,
    'balance', v_bal, 'classified_by', v_by, 'raw', t);
end $$;

-- تحويل بين حساباته: خصم من حساب وإيداع بنفس المبلغ في حساب ثاني خلال ساعة
create or replace function public._pair(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a tx; b tx;
begin
  select * into a from tx where id = p_id;
  if not found or a.pair_id is not null or a.amount is null or a.kind <> 'unknown' or a.account is null then return; end if;
  select * into b from tx x
   where x.id <> a.id and x.pair_id is null and x.kind = 'unknown' and x.dir <> a.dir and x.amount = a.amount
     and x.account is not null and x.account <> a.account and abs(extract(epoch from x.at - a.at)) < 3600
   order by abs(extract(epoch from x.at - a.at)) limit 1;
  if not found then return; end if;
  update tx set kind = 'transfer', pair_id = b.id where id = a.id;
  update tx set kind = 'transfer', pair_id = a.id where id = b.id;
end $$;

-- بداية الشهر المالي: يوم آخر معاش (خلال ٤٥ يوم)، وإلا اليوم الثابت من الإعدادات
create or replace function public._month_start() returns timestamptz
language plpgsql stable security definer set search_path = public as $$
declare z text := coalesce(_set('tz'), 'Asia/Kuwait'); s timestamptz; k timestamp; d int; b timestamp;
begin
  select max(x.at) into s from tx x join incomes i on i.id = x.income_id
   where i.starts_month and x.kind = 'income' and x.at <= now() and x.at > now() - interval '45 days';
  if s is not null then return date_trunc('day', s at time zone z) at time zone z; end if;
  k := now() at time zone z;
  d := least(greatest(coalesce(_set('month_day')::int, 1), 1), 28);
  b := date_trunc('month', k) + make_interval(days => d - 1);
  if b > k then b := b - interval '1 month'; end if;
  return b at time zone z;
end $$;

-- كل اللي تحتاجه الشاشات في رد واحد
create or replace function public._state() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  z text := coalesce(_set('tz'), 'Asia/Kuwait');
  s timestamptz := _month_start(); e timestamptz; today date;
  v_inc numeric; v_com numeric; v_spent numeric; v_extra numeric; v_base numeric; est boolean; j_inc jsonb; j_com jsonb;
begin
  e := ((s at time zone z) + interval '1 month') at time zone z;
  today := (now() at time zone z)::date;

  -- الدخل: اللي نزل فعلاً، والمتوقع للي ما نزل
  select coalesce(jsonb_agg(q.j order by q.sort, q.id), '[]'), coalesce(sum(q.v) filter (where q.b), 0), coalesce(bool_or(q.b and not q.got and q.v > 0), false)
    into j_inc, v_inc, est
    from (select i.id, i.sort, i.in_budget b, a.n > 0 got, case when a.n > 0 then a.total else coalesce(i.expected, 0) end v,
                 to_jsonb(i) || jsonb_build_object('received', a.n > 0, 'received_amount', a.total, 'received_at', a.at) j
            from incomes i cross join lateral (
              select count(*) n, sum(x.amount) total, max(x.at) at from tx x where x.income_id = i.id and x.kind = 'income' and x.at >= s) a
           where i.active) q;
  v_inc := v_inc + coalesce((select sum(amount) from tx where kind = 'income' and in_budget and income_id is null and at >= s), 0);

  -- الالتزامات: الشهرية، والسنوية إذا موعدها داخل هالشهر المالي أو اندفعت فيه
  select coalesce(jsonb_agg(q.j order by q.sort, q.id), '[]'), coalesce(sum(q.v), 0), est or coalesce(bool_or(q.v > 0 and not q.paid), false)
    into j_com, v_com, est
    from (select c.id, c.sort, a.n > 0 paid,
                 case when a.n > 0 then a.total when c.freq = 'monthly' or dd.due then c.amount else 0 end v,
                 to_jsonb(c) || jsonb_build_object('paid', a.n > 0, 'paid_amount', a.total, 'paid_at', a.at, 'due_now', c.freq = 'monthly' or dd.due) j
            from commitments c
            cross join lateral (select count(*) n, sum(x.amount) total, max(x.at) at from tx x
                                 where x.commitment_id = c.id and x.kind = 'expense' and x.at >= s) a
            cross join lateral (select coalesce(bool_or(d >= (s at time zone z)::date and d < (e at time zone z)::date), false) due
                                  from (select make_date(y, c.due_month, least(coalesce(c.day, 1), 28)) d
                                          from generate_series(extract(year from s at time zone z)::int, extract(year from e at time zone z)::int) y
                                         where c.freq = 'yearly' and c.due_month is not null) g) dd
           where c.active) q;

  select coalesce(sum(case when kind = 'expense' then amount else -amount end) filter (where in_budget), 0),
         coalesce(sum(case when kind = 'expense' then amount else -amount end) filter (where not in_budget), 0)
    into v_spent, v_extra
    from tx where at >= s and kind in ('expense','refund') and commitment_id is null and amount is not null;

  v_base := coalesce(_set('budget')::numeric, v_inc - v_com);
  if _set('budget') is not null then est := false; end if;

  return jsonb_build_object(
    'currency', coalesce(_set('currency'), 'KWD'),
    'month_start', s, 'month_end', e,
    'day', least(today - (s at time zone z)::date + 1, (e at time zone z)::date - (s at time zone z)::date),
    'days', (e at time zone z)::date - (s at time zone z)::date,
    'income_total', v_inc, 'commitments_total', v_com, 'base', v_base, 'estimated', est,
    'spent', v_spent, 'remaining', v_base - v_spent, 'extra', v_extra,
    'incomes', j_inc, 'commitments', j_com,
    'categories', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('spent', coalesce(a.v, 0)) order by c.sort, c.id), '[]')
                     from categories c left join lateral (
                       select sum(case when x.kind = 'expense' then x.amount else -x.amount end) v from tx x
                        where x.category_id = c.id and x.kind in ('expense','refund') and x.in_budget and x.commitment_id is null and x.at >= s) a on true
                    where c.active or coalesce(a.v, 0) <> 0),
    'uncategorized', (select coalesce(sum(case when kind = 'expense' then amount else -amount end), 0) from tx
                       where at >= s and kind in ('expense','refund') and in_budget and commitment_id is null and category_id is null),
    'tx', (select coalesce(jsonb_agg(to_jsonb(x) - 'raw_hash' || jsonb_build_object('in_month', x.at >= s,
                    'needs', x.kind = 'unknown' or x.amount is null
                             or (x.kind in ('expense','refund') and x.category_id is null and x.commitment_id is null)) order by x.at desc, x.id desc), '[]')
             from (select * from tx where kind <> 'ignored' order by at desc, id desc limit 500) x),
    'rules', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id desc), '[]') from rules r),
    'accounts', (select coalesce(jsonb_agg(to_jsonb(a) order by a.last4), '[]') from accounts a),
    'settings', (select coalesce(jsonb_object_agg(key, value), '{}') from settings where key in ('currency','month_day','budget','fx_USD','fx_fee_pct')));
end $$;

-- ---------- ٥. الدوال اللي يناديها التطبيق (كلها بمفتاح التلفون) ----------

-- أول تلفون يفتح التطبيق يصير صاحبه. true = هذا التلفون هو الصاحب
create or replace function public.claim(p_key text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if length(coalesce(p_key, '')) < 40 then return false; end if;
  insert into owner (id, key_hash) values (1, encode(sha256(convert_to(p_key, 'UTF8')), 'hex')) on conflict (id) do nothing;
  return _key_ok(p_key);
end $$;

create or replace function public.get_state(p_key text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  return _state();
end $$;

-- رسالة بنك: تنقرا وتنسجل. المكررة ما تنعاد
create or replace function public.add_message(p_key text, p_text text, p_at timestamptz default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare j jsonb; h text; v_id bigint; v_at timestamptz := coalesce(p_at, now());
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  j := _parse(p_text);
  if coalesce((j->>'ignore')::boolean, false) then
    insert into skipped (at, why, raw) values (v_at, j->>'why', j->>'raw');
    delete from skipped where at < now() - interval '60 days';
    return jsonb_build_object('ignored', true, 'why', j->>'why');
  end if;
  h := md5(j->>'raw');
  -- فيها رصيد = الرسالة فريدة. بدون رصيد = المكررة خلال ٣ دقايق بس
  select id into v_id from tx where raw_hash = h
     and (j->>'balance' is not null or abs(extract(epoch from at - v_at)) < 180) limit 1;
  if found then return jsonb_build_object('id', v_id, 'dup', true); end if;
  insert into tx (at, dir, kind, amount, approx, currency_original, amount_original, account, merchant,
                  category_id, commitment_id, income_id, in_budget, balance, raw, raw_hash, classified_by)
  values (v_at, j->>'dir', j->>'kind', (j->>'amount')::numeric, (j->>'approx')::boolean, j->>'currency_original',
          (j->>'amount_original')::numeric, j->>'account', j->>'merchant', (j->>'category_id')::bigint, (j->>'commitment_id')::bigint,
          (j->>'income_id')::bigint, (j->>'in_budget')::boolean, (j->>'balance')::numeric, j->>'raw', h, j->>'classified_by')
  returning id into v_id;
  perform _pair(v_id);
  return (select to_jsonb(x) - 'raw_hash' from tx x where x.id = v_id);
end $$;

-- حركة يدوية (كاش مثلاً)
create or replace function public.add_manual(p_key text, p_dir text, p_amount numeric, p_category_id bigint default null,
                                              p_details text default null, p_at timestamptz default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_dir not in ('in','out') or coalesce(p_amount, 0) <= 0 then raise exception 'bad input'; end if;
  insert into tx (at, dir, kind, amount, category_id, details, source, classified_by)
  values (coalesce(p_at, now()), p_dir, case when p_dir = 'in' then 'income' else 'expense' end, p_amount,
          p_category_id, nullif(btrim(coalesce(p_details, '')), ''), 'manual', 'app');
  return _state();
end $$;

-- تصنيف أو تعديل حركة. وإذا p_learn فيه كلمة: يتعلمها، ويطبقها على القديم اللي ما تصنف
create or replace function public.edit_tx(p_key text, p_id bigint, p_kind text, p_category_id bigint default null,
                                           p_commitment_id bigint default null, p_income_id bigint default null,
                                           p_in_budget boolean default true, p_amount numeric default null,
                                           p_details text default null, p_learn text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare w text := nullif(btrim(coalesce(p_learn, '')), ''); c bigint; o bigint; i bigint;
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  c := case when p_kind in ('expense','refund') and p_commitment_id is null then p_category_id end;
  o := case when p_kind = 'expense' then p_commitment_id end;
  i := case when p_kind = 'income' then p_income_id end;
  update tx set kind = p_kind, category_id = c, commitment_id = o, income_id = i, in_budget = coalesce(p_in_budget, true),
         approx = approx and p_amount is not distinct from amount, amount = coalesce(p_amount, amount),
         details = nullif(btrim(coalesce(p_details, '')), ''), classified_by = 'app'
   where id = p_id;
  if not found then raise exception 'no such tx'; end if;
  if w is not null then
    if length(w) < 3 then raise exception 'word too short'; end if;
    insert into rules (pattern, category_id, commitment_id, income_id, kind, in_budget) values (w, c, o, i, p_kind, coalesce(p_in_budget, true))
    on conflict (pattern) do update set category_id = excluded.category_id, commitment_id = excluded.commitment_id,
      income_id = excluded.income_id, kind = excluded.kind, in_budget = excluded.in_budget;
    update tx set kind = p_kind, category_id = c, commitment_id = o, income_id = i, in_budget = coalesce(p_in_budget, true), classified_by = 'rule'
     where id <> p_id and classified_by is distinct from 'app' and pair_id is null and position(lower(w) in lower(coalesce(raw, ''))) > 0
       and (p_kind in ('transfer','card_payment','ignored') or (dir = 'in') = (p_kind in ('income','refund')));
    -- استرجاعات نفس المحل تاخذ نفس القسم
    if p_kind = 'expense' then
      update tx set category_id = c, in_budget = coalesce(p_in_budget, true), classified_by = 'rule'
       where kind = 'refund' and category_id is null and classified_by is distinct from 'app' and position(lower(w) in lower(coalesce(raw, ''))) > 0;
    end if;
  end if;
  return _state();
end $$;

create or replace function public.delete_tx(p_key text, p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  delete from tx where id = p_id;
  return _state();
end $$;

-- إضافة أو تعديل من شاشة الإعدادات. p_table: categories / commitments / incomes / accounts / settings
create or replace function public.save_item(p_key text, p_table text, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id bigint := nullif(p_data->>'id', '')::bigint; n text := nullif(btrim(coalesce(p_data->>'name', '')), '');
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_table in ('categories','commitments','incomes') and n is null then raise exception 'name required'; end if;
  if p_table = 'categories' then
    if v_id is null then insert into categories (name) values (n) on conflict (name) do update set active = true returning id into v_id; end if;
    update categories set name = n, color = p_data->>'color', icon = p_data->>'icon', monthly_limit = nullif(p_data->>'monthly_limit', '')::numeric,
      sort = coalesce(nullif(p_data->>'sort', '')::int, sort), active = coalesce((p_data->>'active')::boolean, true) where id = v_id;
  elsif p_table = 'commitments' then
    if v_id is null then insert into commitments (name) values (n) on conflict (name) do update set active = true returning id into v_id; end if;
    update commitments set name = n, amount = coalesce(nullif(p_data->>'amount', '')::numeric, 0), day = nullif(p_data->>'day', '')::int,
      freq = coalesce(nullif(p_data->>'freq', ''), 'monthly'), due_month = nullif(p_data->>'due_month', '')::int, match = nullif(p_data->>'match', ''),
      sort = coalesce(nullif(p_data->>'sort', '')::int, sort), active = coalesce((p_data->>'active')::boolean, true) where id = v_id;
  elsif p_table = 'incomes' then
    if v_id is null then insert into incomes (name) values (n) on conflict (name) do update set active = true returning id into v_id; end if;
    update incomes set name = n, expected = nullif(p_data->>'expected', '')::numeric, match = nullif(p_data->>'match', ''),
      amount_min = nullif(p_data->>'amount_min', '')::numeric, amount_max = nullif(p_data->>'amount_max', '')::numeric,
      in_budget = coalesce((p_data->>'in_budget')::boolean, true), starts_month = coalesce((p_data->>'starts_month')::boolean, false),
      sort = coalesce(nullif(p_data->>'sort', '')::int, sort), active = coalesce((p_data->>'active')::boolean, true) where id = v_id;
  elsif p_table = 'accounts' then
    insert into accounts (last4, name, type) values (p_data->>'last4', coalesce(n, 'حساب'), coalesce(nullif(p_data->>'type', ''), 'main'))
    on conflict (last4) do update set name = excluded.name, type = excluded.type;
  elsif p_table = 'settings' then
    if p_data->>'key' not in ('month_day','budget','fx_USD','fx_fee_pct','currency') then raise exception 'not editable'; end if;
    update settings set value = nullif(p_data->>'value', '') where key = p_data->>'key';
  else raise exception 'bad table';
  end if;
  return _state();
end $$;

-- الأقسام والالتزامات والدخل تنطفي (الحركات القديمة تبقى). القاعدة تنحذف
create or replace function public.delete_item(p_key text, p_table text, p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not _key_ok(p_key) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_table = 'categories' then update categories set active = false where id = p_id;
  elsif p_table = 'commitments' then update commitments set active = false where id = p_id;
  elsif p_table = 'incomes' then update incomes set active = false where id = p_id;
  elsif p_table = 'rules' then delete from rules where id = p_id;
  else raise exception 'bad table'; end if;
  return _state();
end $$;

-- ---------- ٦. الصلاحيات ----------
do $$
declare f record;
begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('_set','_key_ok','_cur','_parse','_pair','_month_start','_state',
              'claim','get_state','add_message','add_manual','edit_tx','delete_tx','save_item','delete_item') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if left(f.proname, 1) <> '_' then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop;
end $$;

notify pgrst, 'reload schema';
select 'تم ✓' as النتيجة;
