-- Run once in Supabase: SQL Editor -> New query -> paste -> Run.
-- One row per player. Only the server (with the service_role key) can read it:
-- row level security is on and there are no policies.
create table if not exists players (
  id text primary key,
  data jsonb not null
);
alter table players enable row level security;
