-- System Revision 3 (Documents): three stages only, from Ma'am Ellen.
--
--   Stage 1 Pre-Application:  Pre-Application Form (template),
--                             Application Form (OPTIONAL: can be uploaded,
--                             never holds up the stage), Curriculum Vitae
--   Stage 2 Requirements:     Endorsement Letter, Acceptance Letter, MOU,
--                             Parental Consent, Psychological Certificate,
--                             Medical Certificate (issued by the Clinic),
--                             Registration Form (issued by the Registrar)
--   Stage 3 Final Details:    the company and supervisor form (was Stage 4)
--
-- The old Stage 3 "Internship Docs" is removed. Its Psychological and
-- Medical Certificates move to Stage 2, the Enrollment Form becomes the
-- Registration Form in Stage 2, and the two notarized documents are
-- RETIRED (hidden, students' earlier uploads stay in the database).
-- Nothing a student uploaded is deleted: every document of the old
-- Stage 3, retired ones included, is moved before that stage is removed.
--
-- Safe to re-run: the data part runs only while there are 4 stages.

ALTER TABLE ojt_requirement_templates
  ADD COLUMN IF NOT EXISTS optional boolean NOT NULL DEFAULT false;

DO $$
DECLARE
  p1 bigint;
  p2 bigint;
  p3 bigint;
  pf bigint;
BEGIN
  IF (SELECT COUNT(*) FROM ojt_requirement_phases) <= 3 THEN
    RETURN; -- already applied
  END IF;

  SELECT id INTO p1 FROM ojt_requirement_phases WHERE order_index = 1;
  SELECT id INTO p2 FROM ojt_requirement_phases WHERE order_index = 2;
  SELECT id INTO p3 FROM ojt_requirement_phases WHERE order_index = 3;
  SELECT id INTO pf FROM ojt_requirement_phases WHERE kind = 'final_details';

  IF p1 IS NULL OR p2 IS NULL OR p3 IS NULL OR pf IS NULL OR p3 = pf THEN
    RAISE EXCEPTION 'Unexpected stages: run migration_documents_revision.sql first.';
  END IF;

  -- Stage texts.
  UPDATE ojt_requirement_phases
     SET description = 'Submit your Pre-Application Form and CV. The Application Form is optional.'
   WHERE id = p1;
  UPDATE ojt_requirement_phases
     SET description = 'Submit Required Documents to proceed.'
   WHERE id = p2;

  -- Stage 1
  UPDATE ojt_requirement_templates SET sort_order = 1
   WHERE phase_id = p1 AND retired_at IS NULL AND name = 'Pre-Application Form';
  UPDATE ojt_requirement_templates
     SET name = 'Application Form', sort_order = 2, optional = true, upload_required = true,
         description = 'Optional: submit it if you have one'
   WHERE phase_id = p1 AND retired_at IS NULL AND name IN ('Application Letter', 'Application Form');
  UPDATE ojt_requirement_templates SET sort_order = 3
   WHERE phase_id = p1 AND retired_at IS NULL AND name = 'Curriculum Vitae';

  -- Stage 2 (documents already there keep their settings).
  UPDATE ojt_requirement_templates SET sort_order = 1
   WHERE phase_id = p2 AND retired_at IS NULL AND name = 'Endorsement Letter';
  UPDATE ojt_requirement_templates SET sort_order = 2
   WHERE phase_id = p2 AND retired_at IS NULL AND name = 'Acceptance Letter';
  UPDATE ojt_requirement_templates SET name = 'MOU', sort_order = 3
   WHERE phase_id = p2 AND retired_at IS NULL AND name IN ('MOU / MOA', 'MOU');
  UPDATE ojt_requirement_templates SET sort_order = 4
   WHERE phase_id = p2 AND retired_at IS NULL AND name = 'Parental Consent';

  -- From the old Stage 3.
  UPDATE ojt_requirement_templates
     SET phase_id = p2, sort_order = 5, issued_by = NULL
   WHERE phase_id = p3 AND retired_at IS NULL AND name = 'Psychological Certificate';
  UPDATE ojt_requirement_templates
     SET phase_id = p2, sort_order = 6, issued_by = 'Clinic',
         has_template = false, template_url = NULL, template_name = NULL
   WHERE phase_id = p3 AND retired_at IS NULL AND name = 'Medical Certificate';
  UPDATE ojt_requirement_templates
     SET name = 'Registration Form', phase_id = p2, sort_order = 7, issued_by = 'Registrar',
         has_template = false, template_url = NULL, template_name = NULL,
         description = 'Proof of enrollment, issued by the Registrar'
   WHERE phase_id = p3 AND retired_at IS NULL AND name IN ('Enrollment Form', 'Registration Form');

  -- Everything else left in the old Stage 3 (the notarized documents and
  -- any document the Admin added there) is retired.
  UPDATE ojt_requirement_templates SET retired_at = now()
   WHERE phase_id = p3 AND retired_at IS NULL;

  -- Move the retired rows out too, so removing the stage deletes nothing.
  UPDATE ojt_requirement_templates
     SET phase_id = p2, sort_order = 100 + sort_order
   WHERE phase_id = p3;

  DELETE FROM ojt_requirement_phases WHERE id = p3;
  UPDATE ojt_requirement_phases SET order_index = 3 WHERE id = pf;
END $$;
