-- Riff Rush: contas, recordes e ranking
-- Guarda só perfil e resultados. Nenhuma música, áudio ou chart vai para o servidor.

-- Perfil público de cada jogador (criado sozinho quando a conta é criada)
create table if not exists public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  nickname    text not null check (char_length(nickname) between 2 and 20),
  character   text not null default 'MAY',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- Melhor resultado do jogador em cada música + dificuldade.
-- A música é identificada por um "song_key" (hash do chart), nunca pelo arquivo.
create table if not exists public.records (
  user_id     uuid not null references public.profiles (id) on delete cascade,
  song_key    text not null check (char_length(song_key) between 8 and 80),
  song_name   text not null check (char_length(song_name) <= 120),
  artist      text not null default '' check (char_length(artist) <= 120),
  difficulty  text not null check (difficulty in ('Easy', 'Medium', 'Hard', 'Expert')),
  score       integer not null check (score >= 0 and score <= 50000000),
  stars       smallint not null default 0 check (stars between 0 and 5),
  accuracy    real not null default 0 check (accuracy between 0 and 100),
  max_combo   integer not null default 0 check (max_combo >= 0),
  played_at   timestamptz not null default now(),
  primary key (user_id, song_key, difficulty)
);

create index if not exists records_ranking_idx
  on public.records (song_key, difficulty, score desc);

-- Segurança: todo mundo logado vê perfis e recordes (para o ranking),
-- mas cada jogador só cria e altera os próprios.
alter table public.profiles enable row level security;
alter table public.records  enable row level security;

drop policy if exists "perfis visiveis para logados" on public.profiles;
create policy "perfis visiveis para logados" on public.profiles
  for select to authenticated using (true);

drop policy if exists "jogador edita o proprio perfil" on public.profiles;
create policy "jogador edita o proprio perfil" on public.profiles
  for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);

drop policy if exists "recordes visiveis para logados" on public.records;
create policy "recordes visiveis para logados" on public.records
  for select to authenticated using (true);

drop policy if exists "jogador grava os proprios recordes" on public.records;
create policy "jogador grava os proprios recordes" on public.records
  for insert to authenticated with check ((select auth.uid()) = user_id);

drop policy if exists "jogador atualiza os proprios recordes" on public.records;
create policy "jogador atualiza os proprios recordes" on public.records
  for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);

-- Cria o perfil automaticamente no primeiro login (Google ou e-mail)
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = ''
as $$
declare
  nick text;
begin
  nick := coalesce(
    new.raw_user_meta_data ->> 'nickname',
    new.raw_user_meta_data ->> 'name',
    split_part(new.email, '@', 1),
    'Roqueiro'
  );
  nick := left(nick, 20);
  if char_length(nick) < 2 then
    nick := 'Roqueiro';
  end if;
  insert into public.profiles (id, nickname) values (new.id, nick);
  return new;
end;
$$;

revoke execute on function public.handle_new_user() from public, anon, authenticated;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Salva um resultado: só substitui se a pontuação for maior que o recorde guardado
create or replace function public.submit_record(
  p_song_key text, p_song_name text, p_artist text, p_difficulty text,
  p_score integer, p_stars smallint, p_accuracy real, p_max_combo integer
) returns boolean
language plpgsql
security invoker set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  n integer := 0;
begin
  if uid is null then
    raise exception 'precisa estar logado';
  end if;
  insert into public.records as r
    (user_id, song_key, song_name, artist, difficulty, score, stars, accuracy, max_combo)
  values
    (uid, p_song_key, p_song_name, p_artist, p_difficulty, p_score, p_stars, p_accuracy, p_max_combo)
  on conflict (user_id, song_key, difficulty) do update
    set score = excluded.score, stars = greatest(r.stars, excluded.stars),
        accuracy = excluded.accuracy, max_combo = excluded.max_combo, played_at = now()
    where excluded.score > r.score;
  get diagnostics n = row_count;
  return n > 0;
end;
$$;

revoke execute on function public.submit_record(text, text, text, text, integer, smallint, real, integer) from public, anon;
grant execute on function public.submit_record(text, text, text, text, integer, smallint, real, integer) to authenticated;

-- Ranking de uma música (top 50) com o apelido de cada jogador
create or replace view public.ranking
with (security_invoker = true) as
select r.song_key, r.difficulty, r.score, r.stars, r.accuracy, r.max_combo, r.played_at,
       p.nickname, p.character, r.user_id
from public.records r
join public.profiles p on p.id = r.user_id;
