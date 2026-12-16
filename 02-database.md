# 2. Database

Create two related tables and work with them in SQL.

## At a glance

```text
hs_projects                   hs_todos
┌────┬───────┐                ┌────┬────────────┬──────────┬───────┐
│ id │ name  │ 1 ────────── N │ id │ project_id │ owner_id │ title │ ...
└────┴───────┘                └────┴────────────┴──────────┴───────┘
```

One project has many todos. `project_id` says which project a todo belongs to. The lab uses these two tables through scenario 9.

| Concept | What it does | Step |
|---|---|---|
| Primary key | Identifies each row | 2-1 |
| Foreign key | Allows links only to projects that exist | 2-4 |
| Check constraint | Blocks invalid values | 2-4 |
| Transaction | Commits or cancels several changes together | 2-5 |

## 2-1. Create tables

**Input**

```bash
db <<'SQL'
create table public.hs_projects (
  id   bigint generated always as identity primary key,
  name text not null unique
);
create table public.hs_todos (
  id         bigint generated always as identity primary key,
  project_id bigint not null references public.hs_projects(id) on delete cascade,
  owner_id   uuid,
  title      text not null check (length(title) between 1 and 100),
  done       boolean not null default false,
  created_at timestamptz not null default now()
);
\d public.hs_todos
SQL
```

**Output**

```text
CREATE TABLE
CREATE TABLE
                                   Table "public.hs_todos"
   Column   |           Type           | Collation | Nullable |           Default            
------------+--------------------------+-----------+----------+------------------------------
 id         | bigint                   |           | not null | generated always as identity
 project_id | bigint                   |           | not null | 
 owner_id   | uuid                     |           |          | 
 title      | text                     |           | not null | 
 done       | boolean                  |           | not null | false
 created_at | timestamp with time zone |           | not null | now()
Indexes:
    "hs_todos_pkey" PRIMARY KEY, btree (id)
Check constraints:
    "hs_todos_title_check" CHECK (length(title) >= 1 AND length(title) <= 100)
Foreign-key constraints:
    "hs_todos_project_id_fkey" FOREIGN KEY (project_id) REFERENCES hs_projects(id) ON DELETE CASCADE
```

**Explanation**

- `generated always as identity`: the database assigns the number automatically.
- `references ... on delete cascade`: a todo can link only to an existing project, and deleting a project deletes its todos.
- `check`: limits the title to 1–100 characters.
- `owner_id`: the owner of the todo, used for RLS in scenario 5.

## 2-2. Insert rows

**Input**

```bash
db <<'SQL'
insert into hs_projects(name) values ('study'), ('work') returning *;
insert into hs_todos(project_id, title) values
  (1,'install supabase'), (1,'learn RLS'), (2,'write report') returning id, project_id, title, done;
SQL
```

**Output**

```text
 id | name  
----+-------
  1 | study
  2 | work
(2 rows)

INSERT 0 2
 id | project_id |      title       | done 
----+------------+------------------+------
  1 |          1 | install supabase | f
  2 |          1 | learn RLS        | f
  3 |          2 | write report     | f
(3 rows)

INSERT 0 3
```

**Explanation**

`returning` sends back the saved rows right away. This is handy for seeing the generated `id`.

## 2-3. Update and join

**Input**

```bash
db <<'SQL'
update hs_todos set done = true where id = 1 returning id, title, done;
select p.name, count(*) as total, count(*) filter (where t.done) as done
from hs_projects p join hs_todos t on t.project_id = p.id group by p.name order by 1;
SQL
```

**Output**

```text
 id |      title       | done 
----+------------------+------
  1 | install supabase | t
(1 row)

UPDATE 1
 name  | total | done 
-------+-------+------
 study |     2 |    1
 work  |     1 |    0
(2 rows)
```

**Explanation**

`join` connects the two tables, and `group by` counts the todos in each project. Supabase uses standard PostgreSQL SQL.

## 2-4. Insert invalid data

**Input**

```bash
db <<'SQL'
insert into hs_todos(project_id, title) values (999,'no such project');
insert into hs_todos(project_id, title) values (1,'');
SQL
```

**Output**

```text
ERROR:  insert or update on table "hs_todos" violates foreign key constraint "hs_todos_project_id_fkey"
DETAIL:  Key (project_id)=(999) is not present in table "hs_projects".
ERROR:  new row for relation "hs_todos" violates check constraint "hs_todos_title_check"
DETAIL:  Failing row contains (5, 1, null, , f, 2026-12-16 07:32:10.633302+00).
```

**Explanation**

Both failures are intentional. The first row points to a project that does not exist, and the second has an empty title. Database rules apply in the same way whether data comes from SQL, REST, or an app.

Failed attempts also use up a number, so there may be gaps in `id` later. This is normal.

## 2-5. Roll back a transaction

**Input**

```bash
db <<'SQL'
begin;
delete from hs_todos;
select count(*) as inside_tx from hs_todos;
rollback;
select count(*) as after_rollback from hs_todos;
SQL
```

**Output**

```text
BEGIN
DELETE 3
 inside_tx 
-----------
         0
(1 row)

ROLLBACK
 after_rollback 
----------------
              3
(1 row)
```

**Explanation**

Changes made after `begin` are not final until `commit`. All 3 rows were deleted, but `rollback` brought them back.

## 2-6. Check permissions on the new tables

**Input**

```bash
db <<'SQL'
select grantee, string_agg(privilege_type, ', ' order by privilege_type) as privileges
from information_schema.role_table_grants
where table_schema='public' and table_name='hs_todos' group by 1 order by 1;
select relname, relrowsecurity as rls_enabled from pg_class where relname in ('hs_projects','hs_todos');
SQL
```

**Output**

```text
    grantee    |                          privileges                           
---------------+---------------------------------------------------------------
 anon          | DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
 authenticated | DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
 postgres      | DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
 service_role  | DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
(4 rows)

   relname   | rls_enabled 
-------------+-------------
 hs_todos    | f
 hs_projects | f
(2 rows)
```

**Explanation**

**This is one of the most important results in the lab.** No permissions were granted, yet `anon` can select, insert, update, and delete, and RLS is off (`f`). This environment grants permissions on new tables automatically.

---

[Previous](01-architecture.md) | [Index](README.md) | [Next](03-rest-api.md)
