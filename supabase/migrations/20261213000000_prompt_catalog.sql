-- =============================================================================
-- Awesome NotebookLM Prompts — prompt catalog schema (Supabase / Postgres 15+)
-- =============================================================================
-- Tables
--   profiles         one row per auth user (role: user | moderator | admin)
--   categories       style groups A–F from the README
--   tools            target generators (NotebookLM, Kael.im, …)
--   tags             free tags (minimal, neon, japanese, …)
--   prompts          the prompt itself (current body + metadata + counters)
--   prompt_versions  immutable history, written by trigger on every body change
--   prompt_images    example slides (Storage path or external URL)
--   prompt_tags      prompts ⇄ tags
--   prompt_tools     prompts ⇄ tools it was tested with
--   favorites        private bookmarks per user
--   ratings          public 1–5 score per user and prompt
--
-- Conventions: lowercase snake_case, bigint identity keys, timestamptz,
-- text + CHECK instead of varchar(n), an index on every foreign key,
-- RLS enabled on every exposed table, auth.uid() wrapped in (select …).
-- =============================================================================

create extension if not exists citext with schema extensions;

-- Helpers live in a schema that PostgREST does not expose.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon, authenticated;

-- -----------------------------------------------------------------------------
-- Enumerated types
-- -----------------------------------------------------------------------------
create type public.user_role      as enum ('user', 'moderator', 'admin');
create type public.prompt_status  as enum ('draft', 'pending_review', 'published', 'archived');
create type public.prompt_format  as enum ('plain', 'markdown', 'yaml');
create type public.source_platform as enum
  ('original', 'note', 'wechat', 'red', 'x', 'blog', 'github', 'other');

-- -----------------------------------------------------------------------------
-- profiles
-- -----------------------------------------------------------------------------
create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  username     extensions.citext unique
               check (username ~ '^[a-z0-9_]{3,30}$'),
  display_name text check (char_length(display_name) <= 80),
  avatar_url   text,
  role         public.user_role not null default 'user',
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- -----------------------------------------------------------------------------
-- catalog lookups
-- -----------------------------------------------------------------------------
create table public.categories (
  id          smallint generated always as identity primary key,
  code        text not null unique check (code ~ '^[A-Z]$'),
  slug        text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name        text not null,
  description text,
  sort_order  smallint not null default 0
);

create table public.tools (
  id   smallint generated always as identity primary key,
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name text not null,
  url  text
);

create table public.tags (
  id   bigint generated always as identity primary key,
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name text not null
);

-- -----------------------------------------------------------------------------
-- prompts
-- -----------------------------------------------------------------------------
create table public.prompts (
  id              bigint generated always as identity primary key,
  slug            text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  title           text not null check (char_length(title) between 3 and 120),
  summary         text check (char_length(summary) <= 500),
  body            text not null check (char_length(body) between 1 and 50000),
  format          public.prompt_format not null default 'plain',
  language        text not null default 'en' check (language ~ '^[a-z]{2}(-[A-Z]{2})?$'),
  category_id     smallint not null references public.categories (id) on delete restrict,
  author_id       uuid references public.profiles (id) on delete set null,
  status          public.prompt_status not null default 'draft',
  version         integer not null default 1,

  -- attribution of curated prompts (README credits Note, WeChat, RED, X …)
  source_platform public.source_platform not null default 'original',
  source_url      text,
  source_author   text,
  license         text not null default 'CC-BY-4.0',

  -- denormalised counters, maintained by triggers (never written by clients)
  favorites_count integer not null default 0 check (favorites_count >= 0),
  rating_count    integer not null default 0 check (rating_count >= 0),
  rating_sum      integer not null default 0 check (rating_sum >= 0),
  rating_avg      numeric(3, 2) generated always as
                  (case when rating_count > 0
                        then round(rating_sum::numeric / rating_count, 2) end) stored,

  -- 'simple' config: prompts are written in en / ja / es / zh, so no stemming
  search          tsvector generated always as (
                    setweight(to_tsvector('simple', coalesce(title, '')),   'A') ||
                    setweight(to_tsvector('simple', coalesce(summary, '')), 'B') ||
                    setweight(to_tsvector('simple', coalesce(body, '')),    'C')
                  ) stored,

  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  published_at    timestamptz,

  constraint prompts_published_has_date
    check (status <> 'published' or published_at is not null)
);

create index prompts_category_id_idx on public.prompts (category_id);
create index prompts_author_id_idx   on public.prompts (author_id);
create index prompts_search_idx      on public.prompts using gin (search);
-- catalog listing: only published rows, newest first / most popular first
create index prompts_published_recent_idx on public.prompts (published_at desc)
  where status = 'published';
create index prompts_published_popular_idx on public.prompts (favorites_count desc)
  where status = 'published';
-- moderation queue
create index prompts_pending_idx on public.prompts (created_at)
  where status = 'pending_review';

create table public.prompt_versions (
  id          bigint generated always as identity primary key,
  prompt_id   bigint not null references public.prompts (id) on delete cascade,
  version     integer not null,
  body        text not null,
  format      public.prompt_format not null,
  edited_by   uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  unique (prompt_id, version)          -- also serves as the FK index
);
create index prompt_versions_edited_by_idx on public.prompt_versions (edited_by);

create table public.prompt_images (
  id           bigint generated always as identity primary key,
  prompt_id    bigint not null references public.prompts (id) on delete cascade,
  storage_path text,                    -- path inside the 'prompt-images' bucket
  external_url text,                    -- e.g. the hackmd.io images in the README
  alt_text     text,
  sort_order   smallint not null default 0,
  created_at   timestamptz not null default now(),
  constraint prompt_images_one_source
    check (num_nonnulls(storage_path, external_url) = 1)
);
create index prompt_images_prompt_id_idx on public.prompt_images (prompt_id, sort_order);

create table public.prompt_tags (
  prompt_id bigint not null references public.prompts (id) on delete cascade,
  tag_id    bigint not null references public.tags (id) on delete cascade,
  primary key (prompt_id, tag_id)
);
create index prompt_tags_tag_id_idx on public.prompt_tags (tag_id);

create table public.prompt_tools (
  prompt_id bigint   not null references public.prompts (id) on delete cascade,
  tool_id   smallint not null references public.tools (id) on delete cascade,
  primary key (prompt_id, tool_id)
);
create index prompt_tools_tool_id_idx on public.prompt_tools (tool_id);

-- -----------------------------------------------------------------------------
-- user interactions
-- -----------------------------------------------------------------------------
create table public.favorites (
  user_id    uuid   not null references public.profiles (id) on delete cascade,
  prompt_id  bigint not null references public.prompts (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, prompt_id)
);
create index favorites_prompt_id_idx on public.favorites (prompt_id);

create table public.ratings (
  user_id    uuid     not null references public.profiles (id) on delete cascade,
  prompt_id  bigint   not null references public.prompts (id) on delete cascade,
  score      smallint not null check (score between 1 and 5),
  comment    text check (char_length(comment) <= 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, prompt_id)
);
create index ratings_prompt_id_idx on public.ratings (prompt_id);

-- =============================================================================
-- Helper functions (private schema, SECURITY DEFINER, empty search_path)
-- =============================================================================
create or replace function private.is_moderator()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles
    where id = (select auth.uid())
      and role in ('moderator', 'admin')
  );
$$;
revoke execute on function private.is_moderator() from public;
grant  execute on function private.is_moderator() to authenticated;

create or replace function private.can_edit_prompt(p_prompt_id bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.prompts p
    where p.id = p_prompt_id
      and (
        (p.author_id = (select auth.uid()) and p.status in ('draft', 'pending_review'))
        or private.is_moderator()
      )
  );
$$;
revoke execute on function private.can_edit_prompt(bigint) from public;
grant  execute on function private.can_edit_prompt(bigint) to authenticated;

-- =============================================================================
-- Triggers
-- =============================================================================

-- updated_at ------------------------------------------------------------------
create or replace function private.touch_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger profiles_touch before update on public.profiles
  for each row execute function private.touch_updated_at();
create trigger prompts_touch  before update on public.prompts
  for each row execute function private.touch_updated_at();
create trigger ratings_touch  before update on public.ratings
  for each row execute function private.touch_updated_at();

-- new auth user → profile -----------------------------------------------------
create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, avatar_url)
  values (
    new.id,
    new.raw_user_meta_data ->> 'full_name',
    new.raw_user_meta_data ->> 'avatar_url'
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- prompts: authorship, publication date, version bump -------------------------
create or replace function private.prompts_before_write()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    -- logged-in clients always own what they create
    if (select auth.uid()) is not null then
      new.author_id := (select auth.uid());
    end if;
    new.version := 1;
  elsif new.body is distinct from old.body or new.format is distinct from old.format then
    new.version := old.version + 1;
  else
    new.version := old.version;
  end if;

  if new.status = 'published' and new.published_at is null then
    new.published_at := now();
  end if;
  return new;
end;
$$;

create trigger prompts_before_write
  before insert or update on public.prompts
  for each row execute function private.prompts_before_write();

-- prompts: immutable history --------------------------------------------------
create or replace function private.prompts_record_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.version <> old.version then
    insert into public.prompt_versions (prompt_id, version, body, format, edited_by)
    values (new.id, new.version, new.body, new.format, (select auth.uid()));
  end if;
  return null;
end;
$$;

create trigger prompts_record_version
  after insert or update of body, format on public.prompts
  for each row execute function private.prompts_record_version();

-- counters --------------------------------------------------------------------
create or replace function private.favorites_counter()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.prompts set favorites_count = favorites_count + 1 where id = new.prompt_id;
  else
    update public.prompts set favorites_count = favorites_count - 1 where id = old.prompt_id;
  end if;
  return null;
end;
$$;

create trigger favorites_counter
  after insert or delete on public.favorites
  for each row execute function private.favorites_counter();

create or replace function private.ratings_counter()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op in ('UPDATE', 'DELETE') then
    update public.prompts
       set rating_count = rating_count - 1, rating_sum = rating_sum - old.score
     where id = old.prompt_id;
  end if;
  if tg_op in ('INSERT', 'UPDATE') then
    update public.prompts
       set rating_count = rating_count + 1, rating_sum = rating_sum + new.score
     where id = new.prompt_id;
  end if;
  return null;
end;
$$;

create trigger ratings_counter
  after insert or update of score, prompt_id or delete on public.ratings
  for each row execute function private.ratings_counter();

-- =============================================================================
-- Privileges (column-level where clients must not touch some fields)
-- =============================================================================
revoke all on all tables in schema public from anon, authenticated;

grant select on public.categories, public.tools, public.tags,
                public.prompts, public.prompt_versions, public.prompt_images,
                public.prompt_tags, public.prompt_tools, public.ratings
  to anon, authenticated;

grant select on public.profiles, public.favorites to authenticated;
grant select (id, username, display_name, avatar_url) on public.profiles to anon;

-- profiles: a user can edit their public fields, never their role
grant update (username, display_name, avatar_url) on public.profiles to authenticated;

-- prompts: no counters, version, author or dates from the client
grant insert (slug, title, summary, body, format, language, category_id, status,
              source_platform, source_url, source_author, license)
  on public.prompts to authenticated;
grant update (slug, title, summary, body, format, language, category_id, status,
              source_platform, source_url, source_author, license)
  on public.prompts to authenticated;
grant delete on public.prompts to authenticated;

grant insert, update, delete on public.prompt_images, public.prompt_tags,
                                public.prompt_tools to authenticated;
grant insert, delete on public.favorites to authenticated;
grant insert (prompt_id, score, comment), update (score, comment), delete
  on public.ratings to authenticated;

grant insert, update, delete on public.categories, public.tools, public.tags
  to authenticated;   -- still gated by RLS: moderators only

-- =============================================================================
-- Row Level Security
-- =============================================================================
alter table public.profiles        enable row level security;
alter table public.categories      enable row level security;
alter table public.tools           enable row level security;
alter table public.tags            enable row level security;
alter table public.prompts         enable row level security;
alter table public.prompt_versions enable row level security;
alter table public.prompt_images   enable row level security;
alter table public.prompt_tags     enable row level security;
alter table public.prompt_tools    enable row level security;
alter table public.favorites       enable row level security;
alter table public.ratings         enable row level security;

-- profiles --------------------------------------------------------------------
create policy profiles_read on public.profiles
  for select to anon, authenticated using (true);
create policy profiles_update_own on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- lookups: everyone reads, moderators write -----------------------------------
create policy categories_read  on public.categories for select to anon, authenticated using (true);
create policy categories_write on public.categories for all to authenticated
  using ((select private.is_moderator())) with check ((select private.is_moderator()));

create policy tools_read  on public.tools for select to anon, authenticated using (true);
create policy tools_write on public.tools for all to authenticated
  using ((select private.is_moderator())) with check ((select private.is_moderator()));

create policy tags_read  on public.tags for select to anon, authenticated using (true);
create policy tags_write on public.tags for all to authenticated
  using ((select private.is_moderator())) with check ((select private.is_moderator()));

-- prompts ---------------------------------------------------------------------
create policy prompts_read_published on public.prompts
  for select to anon, authenticated
  using (status = 'published');

create policy prompts_read_own on public.prompts
  for select to authenticated
  using (author_id = (select auth.uid()));

create policy prompts_read_moderator on public.prompts
  for select to authenticated
  using ((select private.is_moderator()));

-- authors create drafts or submit for review; publishing is a moderator action
create policy prompts_insert_author on public.prompts
  for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and (status in ('draft', 'pending_review') or (select private.is_moderator()))
  );

create policy prompts_update_author on public.prompts
  for update to authenticated
  using (author_id = (select auth.uid()) and status in ('draft', 'pending_review'))
  with check (author_id = (select auth.uid()) and status in ('draft', 'pending_review', 'archived'));

create policy prompts_update_moderator on public.prompts
  for update to authenticated
  using ((select private.is_moderator()))
  with check ((select private.is_moderator()));

create policy prompts_delete on public.prompts
  for delete to authenticated
  using (
    (author_id = (select auth.uid()) and status = 'draft')
    or (select private.is_moderator())
  );

-- children of prompts: visible when the parent is visible, editable by editors -
-- (the EXISTS subquery runs under the prompts policies above)
create policy prompt_versions_read on public.prompt_versions
  for select to anon, authenticated
  using (exists (select 1 from public.prompts p where p.id = prompt_id));

create policy prompt_images_read on public.prompt_images
  for select to anon, authenticated
  using (exists (select 1 from public.prompts p where p.id = prompt_id));
create policy prompt_images_write on public.prompt_images
  for all to authenticated
  using ((select private.can_edit_prompt(prompt_id)))
  with check ((select private.can_edit_prompt(prompt_id)));

create policy prompt_tags_read on public.prompt_tags
  for select to anon, authenticated
  using (exists (select 1 from public.prompts p where p.id = prompt_id));
create policy prompt_tags_write on public.prompt_tags
  for all to authenticated
  using ((select private.can_edit_prompt(prompt_id)))
  with check ((select private.can_edit_prompt(prompt_id)));

create policy prompt_tools_read on public.prompt_tools
  for select to anon, authenticated
  using (exists (select 1 from public.prompts p where p.id = prompt_id));
create policy prompt_tools_write on public.prompt_tools
  for all to authenticated
  using ((select private.can_edit_prompt(prompt_id)))
  with check ((select private.can_edit_prompt(prompt_id)));

-- favorites: strictly private -------------------------------------------------
create policy favorites_own on public.favorites
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.prompts p
                where p.id = prompt_id and p.status = 'published')
  );

-- ratings: public to read, one per user, only on published prompts ------------
create policy ratings_read on public.ratings
  for select to anon, authenticated using (true);
create policy ratings_insert_own on public.ratings
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.prompts p
                where p.id = prompt_id and p.status = 'published')
  );
create policy ratings_update_own on public.ratings
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create policy ratings_delete_own on public.ratings
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- ratings.user_id is filled from the session, so clients never send it
alter table public.ratings alter column user_id set default auth.uid();
alter table public.favorites alter column user_id set default auth.uid();

-- =============================================================================
-- Search RPC (invoker rights → RLS applies)
-- =============================================================================
create or replace function public.search_prompts(
  q        text,
  category text default null,
  lim      integer default 20,
  off      integer default 0
)
returns setof public.prompts
language sql
stable
security invoker
set search_path = ''
as $$
  select p.*
  from public.prompts p
  left join public.categories c on c.id = p.category_id
  where p.status = 'published'
    and (q is null or q = '' or p.search @@ websearch_to_tsquery('simple', q))
    and (category is null or c.slug = category or c.code = upper(category))
  order by
    case when q is null or q = '' then 0
         else ts_rank(p.search, websearch_to_tsquery('simple', q)) end desc,
    p.published_at desc
  limit least(greatest(lim, 1), 100)
  offset greatest(off, 0);
$$;
grant execute on function public.search_prompts(text, text, integer, integer)
  to anon, authenticated;
