-- FICTIONAL v0.2 sample data: objectives, mastery checks, practice, the Body, StudentOS state.
-- Objectives here are short placeholders (6 per course) for tests and demos. The reviewed course
-- maps come from OmaMastery's drafts/spring-2027/ and replace these when Seno approves them.

begin;

-- ---------------------------------------------------------------- consent for the v0.2 purposes
-- Mateo: mastery, moments, locker_sync, research all yes.
-- Iris:  mastery and locker_sync yes; moments and research no.
-- Ben:   mastery yes; locker_sync yes; moments yes; research not asked yet.
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, policy_id, granted_at) values
  ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004', 'mastery',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004', 'moments',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004', 'locker_sync', 'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004', 'research',    'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005', 'mastery',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005', 'locker_sync', 'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005', 'moments',     'denied',  '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005', 'research',    'denied',  '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'mastery',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'locker_sync', 'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12'),
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'moments',     'granted', '1a000000-0000-4000-8000-000000000001', '2026-12-12');

-- ---------------------------------------------------------------- objectives (6 per course)
insert into objective (course_id, code, i_can, in_person_check, sort)
select c.id, v.code, v.i_can, v.chk, v.sort
from (values
  ('TF', 'TF-01', 'I can move around and change files from the command line.',            'Navigate and reorganize a folder live at the desk, explaining each command.', 1),
  ('TF', 'TF-02', 'I can explain and change file permissions.',                           'Read an ls -l listing aloud and fix a permission problem.', 2),
  ('TF', 'TF-03', 'I can track my work with Git: commit, branch, merge.',                 'Make a branch, commit, and merge on the teacher''s prompt, AI off.', 3),
  ('TF', 'TF-04', 'I can write a short Python program with loops and functions.',         'Write and explain a 15-line program on paper or an offline laptop.', 4),
  ('TF', 'TF-05', 'I can protect my accounts and data.',                                  'Explain a phishing example and set up a strong passphrase scheme.', 5),
  ('TF', 'TF-06', 'I can explain how an AI model makes text and why it can be wrong.',    'Explain-back with a whiteboard sketch; answer two follow-up questions.', 6),
  ('ACS', 'ACS-01', 'I can read unfamiliar code and say what it does.',                   'Trace a 40-line program aloud, AI off.', 1),
  ('ACS', 'ACS-02', 'I can write tests that catch a real bug.',                           'Write a failing test for a planted bug at the desk.', 2),
  ('ACS', 'ACS-03', 'I can build a small web page with HTML, CSS and JavaScript.',        'Build a form that validates input, offline.', 3),
  ('ACS', 'ACS-04', 'I can explain how an API and a database fit together.',              'Draw request → server → query → response and defend it.', 4),
  ('ACS', 'ACS-05', 'I can find the security mistake in a login flow.',                   'Spot and explain the flaw in a printed code sample.', 5),
  ('ACS', 'ACS-06', 'I can audit what an agent really did.',                              'Given an agent transcript and diff, find what it changed and what it claimed, AI off.', 6),
  ('APCSP', 'CSP-01', 'I can explain how data is represented in bits.',                   'Convert and explain binary, text and image examples at the board.', 1),
  ('APCSP', 'CSP-02', 'I can explain how the Internet moves data.',                       'Walk a packet from laptop to server with a drawn diagram.', 2),
  ('APCSP', 'CSP-03', 'I can write programs with lists, loops and procedures.',           'Write and trace a list procedure on paper.', 3),
  ('APCSP', 'CSP-04', 'I can compare algorithms for efficiency.',                         'Explain why one search beats another with a worked example.', 4),
  ('APCSP', 'CSP-05', 'I can weigh the benefits and harms of a computing innovation.',    'Short oral defense of a chosen innovation''s impact.', 5),
  ('APCSP', 'CSP-06', 'I can design a program for a real user.',                          'Explain the user, inputs, outputs and a test plan aloud.', 6),
  ('PHYS', 'PHY-01', 'I can read and draw x–t and v–t graphs.',                           'Explain a motion graph aloud and sketch the matching one.', 1),
  ('PHYS', 'PHY-02', 'I can use Newton''s laws to predict motion.',                       'Whiteboard a free-body diagram and solve, AI off.', 2),
  ('PHYS', 'PHY-03', 'I can use conservation of energy.',                                 'Solve and explain an energy problem at the desk.', 3),
  ('PHYS', 'PHY-04', 'I can build and measure a circuit with Ohm''s law.',                'Lab practical: build, measure, compare with a hand calculation.', 4),
  ('PHYS', 'PHY-05', 'I can explain the four fundamental forces and where each matters.', 'Explain-back with examples, two follow-up questions.', 5),
  ('PHYS', 'PHY-06', 'I can design a measurement and state its uncertainty.',             'Lab practical: measure g and defend the uncertainty.', 6),
  ('APPHY1', 'AP1-01', 'I can solve kinematics problems in one and two dimensions.',      'AP-style free response at the board, AI off.', 1),
  ('APPHY1', 'AP1-02', 'I can apply force and translational dynamics.',                   'Free-body diagram + solution, explained aloud.', 2),
  ('APPHY1', 'AP1-03', 'I can use work, energy and power.',                               'Energy bar chart and solution at the desk.', 3),
  ('APPHY1', 'AP1-04', 'I can use linear momentum in collisions.',                        'Predict and explain a collision; check with a cart demo.', 4),
  ('APPHY1', 'AP1-05', 'I can analyze torque and rotation.',                              'Whiteboard a rotation problem, AI off.', 5),
  ('APPHY1', 'AP1-06', 'I can model oscillations.',                                       'Lab practical: measure a period and compare with the model.', 6)
) as v(course_code, code, i_can, chk, sort)
join course c on c.code = v.course_code;

-- ---------------------------------------------------------------- mastery checks (in person, by the teacher)
insert into mastery_check (student_person_id, objective_id, level, checked_by, evidence, checked_at)
select s.id, o.id, v.level::mastery_level, '7a000000-0000-4000-8000-000000000001', v.evidence, v.at::timestamptz
from (values
  ('5a000000-0000-4000-8000-000000000004', 'TF-01',  'developing', 'Needed help with relative paths.',          '2026-12-07 10:00-08'),
  ('5a000000-0000-4000-8000-000000000004', 'TF-01',  'proficient', 'Reorganized a folder cleanly, explained.',  '2026-12-14 10:00-08'),
  ('5a000000-0000-4000-8000-000000000004', 'TF-03',  'developing', 'Merged, but unsure about conflicts.',       '2026-12-14 10:20-08'),
  ('5a000000-0000-4000-8000-000000000004', 'PHY-01', 'proficient', 'Matched v–t to x–t without prompting.',     '2026-12-15 13:00-08'),
  ('5a000000-0000-4000-8000-000000000005', 'CSP-01', 'extending',  'Taught the class run-length encoding.',     '2026-12-08 09:00-08'),
  ('5a000000-0000-4000-8000-000000000005', 'AP1-01', 'proficient', 'Clean 2D projectile solution.',             '2026-12-09 11:00-08'),
  ('5a000000-0000-4000-8000-000000000005', 'ACS-06', 'developing', 'Found the change, missed the false claim.', '2026-12-10 14:00-08'),
  ('5a000000-0000-4000-8000-000000000006', 'TF-01',  'not_yet',    'Will retry after practice.',                '2026-12-07 10:30-08'),
  ('5a000000-0000-4000-8000-000000000006', 'TF-01',  'developing', 'Better; still mixes up cd and ls.',         '2026-12-14 10:40-08'),
  ('5a000000-0000-4000-8000-000000000006', 'PHY-04', 'proficient', 'Built and measured; numbers matched.',      '2026-12-11 13:30-08')
) as v(student, code, level, evidence, at)
join person s on s.id = v.student::uuid
join objective o on o.code = v.code;

-- ---------------------------------------------------------------- practice
insert into practice_item (objective_id, prompt, answer_key, created_by, reviewed_by)
select o.id, v.prompt, v.answer, 'teacher', '7a000000-0000-4000-8000-000000000001'
from (values
  ('TF-01', 'What does `cd ..` do?', 'Moves up one folder.'),
  ('TF-03', 'What does `git switch -c fix` do?', 'Creates branch fix and switches to it.'),
  ('PHY-01', 'A flat line on a v–t graph means what?', 'Constant velocity (zero acceleration).')
) as v(code, prompt, answer)
join objective o on o.code = v.code;

insert into practice_attempt (student_person_id, item_id, due_on, attempted_at, correct)
select '5a000000-0000-4000-8000-000000000006', id, '2026-12-16', '2026-12-16 19:00-08', true
from practice_item where prompt like 'What does `cd ..`%';
insert into practice_attempt (student_person_id, item_id, due_on)
select '5a000000-0000-4000-8000-000000000004', id, '2027-01-06' from practice_item where prompt like 'What does `git switch%';

-- ---------------------------------------------------------------- the Body
insert into moment (subject_person_id, author_person_id, text_pointer, tags, captured_via, visible_to_student) values
  ('5a000000-0000-4000-8000-000000000004', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-07 moment.md', '{explained}',            'pocket', true),
  ('5a000000-0000-4000-8000-000000000004', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-09 moment.md', '{served}',               'pocket', true),
  ('5a000000-0000-4000-8000-000000000004', '5a000000-0000-4000-8000-000000000006', 'Inbox/2026-12-10 moment.md', '{encouraged}',           'peer',   true),
  ('5a000000-0000-4000-8000-000000000006', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-08 moment.md', '{stretched}',            'pocket', false),
  ('5a000000-0000-4000-8000-000000000006', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-11 moment.md', '{served,stretched}',     'pocket', true),
  ('5a000000-0000-4000-8000-000000000006', '5a000000-0000-4000-8000-000000000004', 'Inbox/2026-12-12 moment.md', '{explained}',            'peer',   true),
  ('5a000000-0000-4000-8000-000000000004', '7a000000-0000-4000-8000-000000000002', 'Inbox/2026-12-14 moment.md', '{served}',               'pocket', false),
  ('5a000000-0000-4000-8000-000000000006', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-15 moment.md', '{encouraged}',           'pocket', true),
  ('5a000000-0000-4000-8000-000000000004', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-16 moment.md', '{stretched,explained}',  'pocket', true),
  ('5a000000-0000-4000-8000-000000000006', '7a000000-0000-4000-8000-000000000001', 'Inbox/2026-12-17 moment.md', '{served}',               'pocket', false);

insert into gift_observation (person_id, gift, proposed_by, affirmed_by, affirmed_at) values
  ('5a000000-0000-4000-8000-000000000004', 'teaching', 'teacher', '7a000000-0000-4000-8000-000000000001', '2026-12-16'),
  ('5a000000-0000-4000-8000-000000000006', 'service',  'body_agent', null, null);

insert into service_opportunity (id, title, beneficiary, gifts_used, stretch, contact_person_id) values
  ('ca000000-0000-4000-8000-000000000001', 'Tech help desk at lunch',            'Teachers and front office', '{patience,explaining}', 'Helping adults you don''t know', '7a000000-0000-4000-8000-000000000002'),
  ('ca000000-0000-4000-8000-000000000002', 'Teach a grandparent one phone skill', 'A family elder',            '{teaching,care}',       'Slowing down and listening',      null),
  ('ca000000-0000-4000-8000-000000000003', 'Energy audit of the gym',             'Facilities office',          '{craft,service}',       'Presenting to adults',            '7a000000-0000-4000-8000-000000000002');

insert into service_commitment (id, person_id, opportunity_id, invited_by, status, hours) values
  ('cb000000-0000-4000-8000-000000000001', '5a000000-0000-4000-8000-000000000004', 'ca000000-0000-4000-8000-000000000001', '7a000000-0000-4000-8000-000000000001', 'committed', 2.0),
  ('cb000000-0000-4000-8000-000000000002', '5a000000-0000-4000-8000-000000000006', 'ca000000-0000-4000-8000-000000000003', '7a000000-0000-4000-8000-000000000001', 'done', 3.5);

insert into reflection (person_id, commitment_id, text_pointer) values
  ('5a000000-0000-4000-8000-000000000004', 'cb000000-0000-4000-8000-000000000001', 'Activities/Help desk reflection.md'),
  ('5a000000-0000-4000-8000-000000000006', 'cb000000-0000-4000-8000-000000000002', 'Activities/Energy audit reflection.md');

insert into project (name, kind, course_id, owner_person_id, beneficiary, status)
select 'Wolf Shack inventory script', 'frontier', id, '5a000000-0000-4000-8000-000000000004', 'Wolf Shack student store', 'proposed'
from course where code = 'TF';

-- ---------------------------------------------------------------- StudentOS state
insert into section_mode (section_id, mode, set_by, set_at) values
  ('2b000000-0000-4000-8000-000000000001', 'fundamentals', '7a000000-0000-4000-8000-000000000001', '2026-12-14 08:00-08'),
  ('2b000000-0000-4000-8000-000000000001', 'frontier',     '7a000000-0000-4000-8000-000000000001', '2026-12-15 08:00-08'),
  ('2b000000-0000-4000-8000-000000000004', 'fundamentals', null,                                   '2026-12-14 08:00-08');

-- Every rostered student starts at AI level 0 (student AI is off).
insert into ai_level (student_person_id, course_id, level)
select r.student_person_id, s.course_id, 0
from section_roster r join section s on s.id = r.section_id;

insert into locker_ref (person_id, path, note_type, sha256, share, note_updated_at) values
  ('5a000000-0000-4000-8000-000000000004', 'Activities/Help desk reflection.md', 'activity', repeat('a', 64), '{teacher}', '2026-12-16 20:00-08'),
  ('5a000000-0000-4000-8000-000000000006', 'Work/TF/permissions-notes.md',       'work',     repeat('b', 64), '{teacher}', '2026-12-15 18:30-08');

insert into study_condition (section_id, week_of, condition) values
  ('2b000000-0000-4000-8000-000000000001', '2027-01-11', 'ai_off'),
  ('2b000000-0000-4000-8000-000000000001', '2027-01-18', 'ai_on');

commit;
