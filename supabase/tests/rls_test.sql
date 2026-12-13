-- Behavioural tests for the prompt catalog: seed, RLS, triggers, counters.
-- Run with: bash supabase/tests/run_local.sh
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

create function pg_temp.ok(cond boolean, label text) returns void language plpgsql as $$
begin
  if not coalesce(cond, false) then raise exception 'FAIL: %', label; end if;
  raise notice 'ok - %', label;
end $$;

create function pg_temp.fails(stmt text, label text) returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    raise notice 'ok - % (% )', label, sqlerrm;
    return;
  end;
  raise exception 'FAIL: expected an error: %', label;
end $$;

-- Users: alice (author), bob (reader), mia (moderator)
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'alice@example.test', '{"full_name":"Alice"}'),
  ('00000000-0000-0000-0000-00000000000b', 'bob@example.test',   '{}'),
  ('00000000-0000-0000-0000-00000000000c', 'mia@example.test',   '{}');
update public.profiles set role = 'moderator' where id = '00000000-0000-0000-0000-00000000000c';

select pg_temp.ok((select count(*) from public.profiles) = 3, 'auth trigger created 3 profiles');
select pg_temp.ok((select display_name from public.profiles
                   where id = '00000000-0000-0000-0000-00000000000a') = 'Alice', 'profile takes full_name');
select pg_temp.ok((select count(*) from public.prompts where status = 'published') = 18, 'seed: 18 published prompts');
select pg_temp.ok((select count(*) from public.categories) = 6, 'seed: 6 categories');
select pg_temp.ok((select count(*) from public.prompt_versions) = 18, 'seed: one version per prompt');
select pg_temp.ok((select count(*) from public.prompt_images) > 18, 'seed: example images imported');

-- ---------------------------------------------------------------- anon
begin;
set local role anon;
select pg_temp.ok((select count(*) from public.prompts) = 18, 'anon reads published prompts');
select pg_temp.ok((select count(*) from public.search_prompts('neon')) >= 2, 'anon full-text search works');
select pg_temp.ok((select slug from public.search_prompts('mockup') limit 1) = 'studio-mockup-premium',
                  'search ranks the best match first');
select pg_temp.ok((select count(*) from public.search_prompts(null, 'F')) = 1, 'filter by category code');
select pg_temp.fails($$insert into public.prompts (slug, title, body, category_id)
                       values ('x-anon', 'Anon prompt', 'body', 1)$$, 'anon cannot insert');
select pg_temp.fails($$select role from public.profiles$$, 'anon cannot read profile roles');
commit;

-- ---------------------------------------------------------------- alice
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a"}';
insert into public.prompts (slug, title, body, category_id, status)
  values ('alice-draft', 'Alice draft', 'first body', 1, 'draft');
select pg_temp.ok((select author_id from public.prompts where slug = 'alice-draft')
                  = '00000000-0000-0000-0000-00000000000a', 'author_id comes from the session');
update public.prompts set body = 'second body' where slug = 'alice-draft';
select pg_temp.ok((select version from public.prompts where slug = 'alice-draft') = 2, 'body edit bumps version');
update public.prompts set title = 'Alice draft v2' where slug = 'alice-draft';
select pg_temp.ok((select version from public.prompts where slug = 'alice-draft') = 2, 'title edit keeps version');
select pg_temp.ok((select count(*) from public.prompt_versions v join public.prompts p on p.id = v.prompt_id
                   where p.slug = 'alice-draft') = 2, 'history has 2 versions');
insert into public.prompt_tags (prompt_id, tag_id)
  select p.id, t.id from public.prompts p, public.tags t where p.slug = 'alice-draft' and t.slug = 'minimal';
select pg_temp.ok(true, 'author tags own draft');
select pg_temp.fails($$insert into public.prompts (slug, title, body, category_id, status)
                       values ('alice-pub', 'Self published', 'b', 1, 'published')$$, 'author cannot self-publish');
select pg_temp.fails($$update public.prompts set favorites_count = 999 where slug = 'alice-draft'$$,
                     'counters are not client-writable');
select pg_temp.fails($$update public.profiles set role = 'admin'
                       where id = '00000000-0000-0000-0000-00000000000a'$$, 'no role escalation');
update public.profiles set username = 'alice' where id = '00000000-0000-0000-0000-00000000000a';
select pg_temp.fails($$insert into public.categories (code, slug, name) values ('Z', 'zzz', 'Z')$$,
                     'users cannot edit categories');
commit;

-- ---------------------------------------------------------------- bob
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b"}';
select pg_temp.ok((select count(*) from public.prompts where slug = 'alice-draft') = 0, 'drafts are private');
select pg_temp.ok((select count(*) from public.prompt_versions v
                   where not exists (select 1 from public.prompts p where p.id = v.prompt_id)) = 0,
                  'history of hidden prompts is hidden');
update public.prompts set title = 'hijack' where slug = 'modern-newspaper';
select pg_temp.ok((select title from public.prompts where slug = 'modern-newspaper') = 'Modern Newspaper',
                  'others cannot edit published prompts');
select pg_temp.fails($$insert into public.prompt_tags (prompt_id, tag_id)
                       select p.id, t.id from public.prompts p, public.tags t
                       where p.slug = 'modern-newspaper' and t.slug = 'pink'$$, 'cannot tag others prompts');
commit;

-- ---------------------------------------------------------------- mia (moderator)
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000c"}';
select pg_temp.ok((select count(*) from public.prompts where slug = 'alice-draft') = 1, 'moderator sees drafts');
update public.prompts set status = 'published' where slug = 'alice-draft';
select pg_temp.ok((select published_at is not null from public.prompts where slug = 'alice-draft'),
                  'publishing stamps published_at');
commit;

begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a"}';
update public.prompts set body = 'sneaky edit' where slug = 'alice-draft';
select pg_temp.ok((select body from public.prompts where slug = 'alice-draft') = 'second body',
                  'author cannot edit after publication');
insert into public.ratings (prompt_id, score) select id, 3 from public.prompts where slug = 'modern-newspaper';
insert into public.favorites (prompt_id) select id from public.prompts where slug = 'modern-newspaper';
commit;

-- ---------------------------------------------------------------- counters
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b"}';
insert into public.favorites (prompt_id) select id from public.prompts where slug = 'modern-newspaper';
insert into public.ratings (prompt_id, score) select id, 5 from public.prompts where slug = 'modern-newspaper';
select pg_temp.ok((select favorites_count from public.prompts where slug = 'modern-newspaper') = 2, 'favorites counter');
select pg_temp.ok((select rating_avg from public.prompts where slug = 'modern-newspaper') = 4.00, 'rating avg (3+5)/2');
update public.ratings set score = 1
  where user_id = '00000000-0000-0000-0000-00000000000b';
select pg_temp.ok((select rating_avg from public.prompts where slug = 'modern-newspaper') = 2.00, 'avg after re-rating');
select pg_temp.ok((select count(*) from public.favorites) = 1, 'only own favorites are visible');
select pg_temp.ok((select count(*) from public.ratings) = 2, 'ratings are public');
select pg_temp.fails($$insert into public.ratings (prompt_id, score)
                       select id, 9 from public.prompts where slug = 'tech-art-neon'$$, 'score must be 1-5');
select pg_temp.fails($$insert into public.favorites (user_id, prompt_id)
                       select '00000000-0000-0000-0000-00000000000a', id
                       from public.prompts where slug = 'tech-art-neon'$$, 'cannot favorite for someone else');
delete from public.favorites;
select pg_temp.ok((select favorites_count from public.prompts where slug = 'modern-newspaper') = 1,
                  'unfavorite decrements counter');
commit;

\o
\echo 'ALL TESTS PASSED'
