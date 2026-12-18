-- FICTIONAL sample data. Every person here is invented (is_sample = true).
-- The six sample students match Formation Pathways' fixtures/sample/pilot-roster.json.
-- Staff and parents are invented too, with example.org addresses.
-- Fixed UUIDs so tests and other repos can refer to the same people.

begin;

-- ---------------------------------------------------------------- people
insert into person (id, legal_first_name, preferred_name, last_name, birth_date, primary_email, is_sample) values
  -- students
  ('5a000000-0000-4000-8000-000000000001', 'Amara',    null,  'Delacroix',       '2013-03-14', null, true),
  ('5a000000-0000-4000-8000-000000000002', 'Theo',     null,  'Lindqvist',       '2012-11-02', null, true),
  ('5a000000-0000-4000-8000-000000000003', 'Rosalind', 'Roz', 'Achterberg',      '2013-06-21', null, true),
  ('5a000000-0000-4000-8000-000000000004', 'Mateo',    null,  'Villanueva-Park', '2011-04-09', 'mateo.vp@example.org', true),
  ('5a000000-0000-4000-8000-000000000005', 'Iris',     null,  'Okonkwo-Hale',    '2010-09-30', 'iris.oh@example.org', true),
  ('5a000000-0000-4000-8000-000000000006', 'Benedict', 'Ben', 'Szabo',           '2011-01-17', 'ben.szabo@example.org', true),
  -- parents (one per household)
  ('9a000000-0000-4000-8000-000000000001', 'Claire',   null,  'Delacroix',       null, 'claire.d@example.org', true),
  ('9a000000-0000-4000-8000-000000000002', 'Erik',     null,  'Lindqvist',       null, 'erik.l@example.org', true),
  ('9a000000-0000-4000-8000-000000000003', 'Hanna',    null,  'Achterberg',      null, 'hanna.a@example.org', true),
  ('9a000000-0000-4000-8000-000000000004', 'Lucia',    null,  'Villanueva-Park', null, 'lucia.vp@example.org', true),
  ('9a000000-0000-4000-8000-000000000005', 'Chidi',    null,  'Okonkwo-Hale',    null, 'chidi.oh@example.org', true),
  ('9a000000-0000-4000-8000-000000000006', 'Agnes',    null,  'Szabo',           null, 'agnes.s@example.org', true),
  -- staff
  ('7a000000-0000-4000-8000-000000000001', 'Casey',    null,  'Morgan',          null, 'casey.morgan@example.org', true),
  ('7a000000-0000-4000-8000-000000000002', 'Dana',     null,  'Whitfield',       null, 'dana.whitfield@example.org', true);

insert into household (id, display_name, primary_language) values
  ('4a000000-0000-4000-8000-000000000001', 'Delacroix family', 'English'),
  ('4a000000-0000-4000-8000-000000000002', 'Lindqvist family', 'English'),
  ('4a000000-0000-4000-8000-000000000003', 'Achterberg family', 'English'),
  ('4a000000-0000-4000-8000-000000000004', 'Villanueva-Park family', 'Spanish'),
  ('4a000000-0000-4000-8000-000000000005', 'Okonkwo-Hale family', 'English'),
  ('4a000000-0000-4000-8000-000000000006', 'Szabo family', 'English');

insert into household_member (household_id, person_id, relationship, is_primary_contact, can_view_student_records)
select ('4a000000-0000-4000-8000-00000000000' || n)::uuid, ('5a000000-0000-4000-8000-00000000000' || n)::uuid, 'student'::relationship_kind, false, false
from generate_series(1, 6) n
union all
select ('4a000000-0000-4000-8000-00000000000' || n)::uuid, ('9a000000-0000-4000-8000-00000000000' || n)::uuid, 'parent'::relationship_kind, true, true
from generate_series(1, 6) n;

insert into role_assignment (person_id, role, starts_on) values
  ('5a000000-0000-4000-8000-000000000001', 'applicant', '2026-10-01'),
  ('5a000000-0000-4000-8000-000000000002', 'applicant', '2026-10-01'),
  ('5a000000-0000-4000-8000-000000000003', 'applicant', '2026-10-01'),
  ('5a000000-0000-4000-8000-000000000004', 'student',   '2025-08-20'),
  ('5a000000-0000-4000-8000-000000000005', 'student',   '2024-08-20'),
  ('5a000000-0000-4000-8000-000000000006', 'student',   '2025-08-20'),
  ('7a000000-0000-4000-8000-000000000001', 'staff',     '2024-08-01'),
  ('7a000000-0000-4000-8000-000000000002', 'staff',     '2024-08-01');
insert into role_assignment (person_id, role, starts_on)
select ('9a000000-0000-4000-8000-00000000000' || n)::uuid, 'parent'::person_role, '2024-08-01'::date from generate_series(1, 6) n;

insert into staff_profile (person_id, title, department, is_faculty) values
  ('7a000000-0000-4000-8000-000000000001', 'Teacher', 'Science and Technology', true),
  ('7a000000-0000-4000-8000-000000000002', 'Head of School', 'Leadership', false);

-- ---------------------------------------------------------------- calendar and courses
insert into school_year (id, label, starts_on, ends_on) values
  ('3a000000-0000-4000-8000-000000000001', '2026-27', '2026-08-19', '2027-06-04');
insert into term (id, school_year_id, label, starts_on, ends_on) values
  ('3b000000-0000-4000-8000-000000000001', '3a000000-0000-4000-8000-000000000001', 'Spring 2027', '2027-01-05', '2027-06-04');

insert into course (id, code, title, department) values
  ('2a000000-0000-4000-8000-000000000001', 'TF',     'Technology Foundations',          'Science and Technology'),
  ('2a000000-0000-4000-8000-000000000002', 'ACS',    'Advanced CS with AI Agents',      'Science and Technology'),
  ('2a000000-0000-4000-8000-000000000003', 'APCSP',  'AP Computer Science Principles',  'Science and Technology'),
  ('2a000000-0000-4000-8000-000000000004', 'PHYS',   'Physics',                         'Science and Technology'),
  ('2a000000-0000-4000-8000-000000000005', 'APPHY1', 'AP Physics 1',                    'Science and Technology');

insert into section (id, course_id, term_id, teacher_person_id, label)
select ('2b000000-0000-4000-8000-00000000000' || n)::uuid, ('2a000000-0000-4000-8000-00000000000' || n)::uuid,
       '3b000000-0000-4000-8000-000000000001', '7a000000-0000-4000-8000-000000000001', 'Spring 2027'
from generate_series(1, 5) n;

insert into enrollment (student_person_id, school_year_id, grade_level, status, entered_on) values
  ('5a000000-0000-4000-8000-000000000004', '3a000000-0000-4000-8000-000000000001', 10, 'enrolled', '2025-08-20'),
  ('5a000000-0000-4000-8000-000000000005', '3a000000-0000-4000-8000-000000000001', 11, 'enrolled', '2024-08-20'),
  ('5a000000-0000-4000-8000-000000000006', '3a000000-0000-4000-8000-000000000001', 10, 'enrolled', '2025-08-20');

-- Rosters: Mateo (TF, Physics), Iris (AP CSP, AP Physics 1, Advanced CS), Ben (TF, AP CSP, Physics).
insert into section_roster (section_id, student_person_id, added_on) values
  ('2b000000-0000-4000-8000-000000000001', '5a000000-0000-4000-8000-000000000004', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000004', '5a000000-0000-4000-8000-000000000004', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000003', '5a000000-0000-4000-8000-000000000005', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000005', '5a000000-0000-4000-8000-000000000005', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000002', '5a000000-0000-4000-8000-000000000005', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000001', '5a000000-0000-4000-8000-000000000006', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000003', '5a000000-0000-4000-8000-000000000006', '2027-01-05'),
  ('2b000000-0000-4000-8000-000000000004', '5a000000-0000-4000-8000-000000000006', '2027-01-05');

insert into application (applicant_person_id, household_id, entry_year, grade_applying, status, submitted_at, decision, decided_at) values
  ('5a000000-0000-4000-8000-000000000001', '4a000000-0000-4000-8000-000000000001', 2027, 9, 'submitted', '2026-11-20', null, null),
  ('5a000000-0000-4000-8000-000000000002', '4a000000-0000-4000-8000-000000000002', 2027, 9, 'started',   null,         null, null),
  ('5a000000-0000-4000-8000-000000000003', '4a000000-0000-4000-8000-000000000003', 2027, 9, 'decided',   '2026-11-02', 'admitted', '2026-12-10');

-- ---------------------------------------------------------------- consent (fictional, mixed on purpose)
insert into policy (id, name, version, approved_on, effective_on) values
  ('1a000000-0000-4000-8000-000000000001', 'Family consent (FICTIONAL DRAFT for tests)', '0', '2026-12-01', '2026-12-01');

-- Mateo: AI processing yes, share with family yes.
-- Iris:  AI processing NO, share with family yes.
-- Ben:   AI processing granted then revoked; share with family yes.
-- Applicants: no grants at all.
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, policy_id, granted_at, revoked_at) values
  ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004', 'ai_processing',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-02', null),
  ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004', 'share_with_family', 'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-02', null),
  ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005', 'ai_processing',     'denied',  '1a000000-0000-4000-8000-000000000001', '2026-12-03', null),
  ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005', 'share_with_family', 'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-03', null),
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'ai_processing',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-02', '2026-12-09'),
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'share_with_family', 'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-02', null);

-- ---------------------------------------------------------------- formation (a little, for views)
insert into skill (id, name, category, description) values
  ('6a000000-0000-4000-8000-000000000001', 'Explains clearly',     'character', 'Helps another person understand an idea'),
  ('6a000000-0000-4000-8000-000000000002', 'Perseveres',           'character', 'Keeps going on a hard problem'),
  ('6a000000-0000-4000-8000-000000000003', 'Command line fluency', 'technical', 'Navigates and changes files from a terminal');

insert into observation (id, student_person_id, observer_person_id, observed_at, summary, visibility) values
  ('6b000000-0000-4000-8000-000000000001', '5a000000-0000-4000-8000-000000000004', '7a000000-0000-4000-8000-000000000001', '2026-12-10 10:15-08', 'Walked a classmate through git branches without being asked.', 'staff'),
  ('6b000000-0000-4000-8000-000000000002', '5a000000-0000-4000-8000-000000000006', '7a000000-0000-4000-8000-000000000001', '2026-12-11 13:40-08', 'Stayed after class to finish a circuit lab and helped clean up.', 'staff');
insert into observation_skill values
  ('6b000000-0000-4000-8000-000000000001', '6a000000-0000-4000-8000-000000000001'),
  ('6b000000-0000-4000-8000-000000000002', '6a000000-0000-4000-8000-000000000002');

insert into mastery_tier (level, name, unlocks) values
  (1, 'Foundations',  '{"launcher": ["pacterminus"]}'),
  (2, 'Builder',      '{"launcher": ["omascholar", "omadesmos"], "github": "member"}'),
  (3, 'Mentor-track', '{"github": "maintain", "vercel": "member"}');

-- ---------------------------------------------------------------- systems Salty draws from
insert into source_system (name, status) values
  ('Website (SoSimple)', 'active'), ('Finalsite', 'retiring'), ('Clarity', 'active'),
  ('Blackbaud', 'absorbing'), ('Canvas', 'absorbing'), ('Google Drive', 'active'),
  ('Square', 'active'), ('Department tools', 'active'), ('Alumni spreadsheet', 'retiring');

commit;
