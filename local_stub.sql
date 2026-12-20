-- শুধু LOCAL Postgres-এ test করার জন্য। Supabase-এ চালাবেন না (ওখানে এগুলো আগে থেকেই আছে)।
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users (
  id uuid primary key, email text, phone text, raw_user_meta_data jsonb default '{}'
);
create function auth.uid() returns uuid language sql stable as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
