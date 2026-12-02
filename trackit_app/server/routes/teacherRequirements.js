const express = require('express');
const pool = require('../db');
const { requireInstructorAuth } = require('../middleware/instructorAuth');
const { loadAssignedStudents } = require('./teacherStudents');

const { REQUIRED_TEMPLATES, loadPhasesAndTemplates, buildPhases, companyConfirmedFor } = require('../utils/requirementPhases');
const { visibleToStudent, formatDue } = require('../utils/scheduledRequirements');

const router = express.Router();
router.use(requireInstructorAuth);

// Instructors review requirement submissions only. The Official
// Requirements catalog and its template files are managed by the Admin
// (routes/adminRequirements.js, System Revisions item 15), and
// instructors can no longer create additional requirements.

// A document counts toward "Completed" once approved, "Needs Review" once
// submitted and awaiting a decision, everything else ("missing", "pending",
// "rejected" -- i.e. needs the student to (re-)upload) counts as "Pending".
function bucketOf(status) {
  if (status === 'approved') return 'completed';
  if (status === 'submitted') return 'needsReview';
  return 'pending';
}

// Every assigned student's Official Requirements progress, for the
// "OJT Requirements" student list. Official-only (custom requirements are
// counted separately in the per-student detail view).
router.get('/students', async (req, res) => {
  try {
    const students = await loadAssignedStudents(req.instructorId);
    if (students.length === 0) {
      return res.json({ success: true, students: [] });
    }

    // Only documents students must upload (not retired, not download-only).
    const totalResult = await pool.query(`SELECT COUNT(*)::int AS total FROM ojt_requirement_templates WHERE ${REQUIRED_TEMPLATES}`);
    const totalDocuments = totalResult.rows[0].total;

    const studentIds = students.map((s) => s.id);
    const submissionsResult = await pool.query(
      `SELECT s.student_id, s.status FROM student_requirement_submissions s
       JOIN ojt_requirement_templates t ON t.id = s.requirement_template_id
       WHERE s.student_id = ANY($1::bigint[]) AND t.retired_at IS NULL AND t.upload_required AND NOT t.optional`,
      [studentIds],
    );
    const byStudent = new Map();
    for (const row of submissionsResult.rows) {
      const list = byStudent.get(row.student_id) || [];
      list.push(row.status);
      byStudent.set(row.student_id, list);
    }

    let { search, status } = req.query;
    let result = students.map((student) => {
      const statuses = byStudent.get(student.id) || [];
      const completed = statuses.filter((s) => bucketOf(s) === 'completed').length;
      const needsReview = statuses.filter((s) => bucketOf(s) === 'needsReview').length;
      const pending = totalDocuments - completed - needsReview;
      return {
        id: Number(student.id),
        name: student.name,
        avatarUrl: student.avatar_url,
        course: student.course,
        section: student.section,
        studentNumber: student.student_number,
        classId: student.class_id != null ? Number(student.class_id) : null,
        totalDocuments,
        completedCount: completed,
        needsReviewCount: needsReview,
        pendingCount: pending,
        progress: totalDocuments > 0 ? completed / totalDocuments : 0,
      };
    });

    if (search) {
      const query = search.toString().toLowerCase();
      result = result.filter((s) => s.name.toLowerCase().includes(query));
    }
    if (status === 'needsReview') {
      result = result.filter((s) => s.needsReviewCount > 0);
    } else if (status === 'completed') {
      result = result.filter((s) => s.completedCount === s.totalDocuments && s.totalDocuments > 0);
    } else if (status === 'pending') {
      result = result.filter((s) => s.pendingCount > 0);
    }

    res.json({ success: true, students: result });
  } catch (error) {
    console.error('Get requirement students error:', error);
    res.status(500).json({ success: false, message: 'Failed to load students.' });
  }
});

async function assertOwnsStudent(instructorId, studentId) {
  const result = await pool.query(
    `SELECT s.id FROM students s
     JOIN student_profiles sp ON sp.student_id = s.id
     WHERE s.id = $1 AND sp.adviser_id = $2`,
    [studentId, instructorId],
  );
  return result.rows.length > 0;
}

// Official Requirements (phases/templates) + Additional Requirements
// (custom, targeted at the student's class), both merged with this
// student's real submissions -- the same shape the student's own
// GET /api/requirements uses, plus reviewer-facing fields.
router.get('/students/:studentId', async (req, res) => {
  try {
    const studentId = Number(req.params.studentId);
    const owns = await assertOwnsStudent(req.instructorId, studentId);
    if (!owns) {
      return res.status(404).json({ success: false, message: 'Student not found or not assigned to you.' });
    }

    const studentResult = await pool.query(
      'SELECT id, name, avatar_url, course, section FROM students WHERE id = $1',
      [studentId],
    );
    const student = studentResult.rows[0];

    const [{ phases: phaseRows, templates }, submissionsResult, companyConfirmed] = await Promise.all([
      loadPhasesAndTemplates(),
      pool.query('SELECT * FROM student_requirement_submissions WHERE student_id = $1', [studentId]),
      companyConfirmedFor(studentId),
    ]);
    const submissionsByTemplate = new Map(
      submissionsResult.rows.map((s) => [String(s.requirement_template_id), s]),
    );

    const phases = buildPhases({
      phases: phaseRows,
      templates,
      submissionsByTemplate,
      companyConfirmed,
      toDocument: (template, submission) => {
          return {
            id: Number(template.id),
            submissionId: submission ? Number(submission.id) : null,
            name: template.name,
            description: template.description,
            status: submission ? submission.status : 'missing',
            uploadedFileName: submission ? submission.uploaded_file_name : null,
            uploadedFileUrl: submission ? submission.uploaded_file_url : null,
            submittedAt: submission ? submission.submitted_at : null,
            reviewedAt: submission ? submission.reviewed_at : null,
            remarks: submission ? submission.remarks : null,
          };
      },
    }).map((phase) => ({
      ...phase,
      id: Number(phase.id),
      // Download-only documents have nothing for the instructor to review.
      documents: phase.documents.filter((d) => d.uploadRequired),
      companyConfirmed: phase.kind === 'final_details' ? companyConfirmed : undefined,
    }));

    const customResult = await pool.query(
      `SELECT cr.*, scs.id AS submission_id, scs.status AS submission_status,
              scs.uploaded_file_name, scs.uploaded_file_url, scs.submitted_at,
              scs.reviewed_at, scs.remarks, scs.is_late
       FROM custom_requirements cr
       LEFT JOIN student_custom_requirement_submissions scs
         ON scs.custom_requirement_id = cr.id AND scs.student_id = $1
       WHERE ${visibleToStudent(1)}
         AND (cr.instructor_id = $2 OR cr.audience = 'all_students')
       ORDER BY COALESCE(cr.due_at, cr.created_at) DESC`,
      [studentId, req.instructorId],
    );
    const customRequirements = customResult.rows.map((row) => ({
      id: Number(row.id),
      submissionId: row.submission_id ? Number(row.submission_id) : null,
      name: row.period ? `${row.title} (${row.period})` : row.title,
      // OJT office requirements: who posted it, the due time and lateness.
      description: row.audience === 'all_students'
        ? [
            `From the OJT office${row.due_at ? ` · due ${formatDue(row.due_at)}` : ''}${row.is_late ? ' · submitted late' : ''}`,
            row.description,
          ].filter(Boolean).join('\n')
        : row.description,
      deadline: row.deadline,
      dueAt: row.due_at || null,
      fromOffice: row.audience === 'all_students',
      isLate: Boolean(row.is_late),
      status: row.submission_status || 'missing',
      uploadedFileName: row.uploaded_file_name,
      uploadedFileUrl: row.uploaded_file_url,
      submittedAt: row.submitted_at,
      reviewedAt: row.reviewed_at,
      remarks: row.remarks,
    }));

    const allDocs = [...phases.flatMap((p) => p.documents), ...customRequirements];
    const summary = {
      completed: allDocs.filter((d) => bucketOf(d.status) === 'completed').length,
      needsReview: allDocs.filter((d) => bucketOf(d.status) === 'needsReview').length,
      pending: allDocs.filter((d) => bucketOf(d.status) === 'pending').length,
    };

    res.json({
      success: true,
      student: {
        id: Number(student.id),
        name: student.name,
        avatarUrl: student.avatar_url,
        course: student.course,
        section: student.section,
      },
      summary,
      phases,
      customRequirements,
    });
  } catch (error) {
    console.error('Get requirement student detail error:', error);
    res.status(500).json({ success: false, message: 'Failed to load student requirements.' });
  }
});

async function notifyStudentOfDecision(studentId, { requirementName, decision, remarks }) {
  const title = decision === 'approved' ? 'Requirement Approved' : 'Requirement Needs Re-upload';
  const message =
    decision === 'approved'
      ? `Your instructor approved "${requirementName}".`
      : `Your instructor requested a re-upload for "${requirementName}"${remarks ? `: ${remarks}` : '.'}`;
  await pool.query(
    `INSERT INTO notifications (receiver_id, category, title, message, related_module)
     VALUES ($1, 'instructor', $2, $3, 'requirements')`,
    [studentId, title, message],
  );
}

// Approve or request a re-upload for an Official Requirement submission.
router.patch('/submissions/:submissionId', async (req, res) => {
  try {
    const submissionId = Number(req.params.submissionId);
    const { decision, remarks } = req.body;
    if (decision !== 'approved' && decision !== 'rejected') {
      return res.status(400).json({ success: false, message: 'decision must be "approved" or "rejected".' });
    }

    const existing = await pool.query(
      `SELECT srs.*, t.name AS template_name FROM student_requirement_submissions srs
       JOIN ojt_requirement_templates t ON t.id = srs.requirement_template_id
       JOIN student_profiles sp ON sp.student_id = srs.student_id
       WHERE srs.id = $1 AND sp.adviser_id = $2`,
      [submissionId, req.instructorId],
    );
    if (existing.rows.length === 0) {
      return res.status(404).json({ success: false, message: 'Submission not found.' });
    }
    const submission = existing.rows[0];

    const updated = await pool.query(
      `UPDATE student_requirement_submissions
       SET status = $1, remarks = $2, reviewed_at = now(), reviewed_by = $3, updated_at = now()
       WHERE id = $4
       RETURNING *`,
      [decision, remarks || null, req.instructorId, submissionId],
    );

    try {
      await notifyStudentOfDecision(submission.student_id, {
        requirementName: submission.template_name,
        decision,
        remarks,
      });
    } catch (notifyError) {
      console.error('Notify student of requirement decision error:', notifyError);
    }

    res.json({ success: true, submission: updated.rows[0] });
  } catch (error) {
    console.error('Review requirement submission error:', error);
    res.status(500).json({ success: false, message: 'Failed to save decision.' });
  }
});

// Approve or request a re-upload for an Additional (custom) Requirement
// submission. Uses the same status enum and decision flow as official ones.
router.patch('/custom-submissions/:submissionId', async (req, res) => {
  try {
    const submissionId = Number(req.params.submissionId);
    const { decision, remarks } = req.body;
    if (decision !== 'approved' && decision !== 'rejected') {
      return res.status(400).json({ success: false, message: 'decision must be "approved" or "rejected".' });
    }

    const existing = await pool.query(
      `SELECT scs.*, cr.title FROM student_custom_requirement_submissions scs
       JOIN custom_requirements cr ON cr.id = scs.custom_requirement_id
       WHERE scs.id = $1 AND (
         cr.instructor_id = $2
         -- OJT office requirements: for the instructor's own students.
         OR (cr.audience = 'all_students' AND EXISTS (
           SELECT 1 FROM student_profiles sp JOIN instructor_classes ic ON ic.id = sp.class_id
           WHERE sp.student_id = scs.student_id AND ic.instructor_id = $2))
       )`,
      [submissionId, req.instructorId],
    );
    if (existing.rows.length === 0) {
      return res.status(404).json({ success: false, message: 'Submission not found.' });
    }
    const submission = existing.rows[0];

    const updated = await pool.query(
      `UPDATE student_custom_requirement_submissions
       SET status = $1, remarks = $2, reviewed_at = now(), reviewed_by = $3, updated_at = now()
       WHERE id = $4
       RETURNING *`,
      [decision, remarks || null, req.instructorId, submissionId],
    );

    try {
      await notifyStudentOfDecision(submission.student_id, {
        requirementName: submission.title,
        decision,
        remarks,
      });
    } catch (notifyError) {
      console.error('Notify student of custom requirement decision error:', notifyError);
    }

    res.json({ success: true, submission: updated.rows[0] });
  } catch (error) {
    console.error('Review custom requirement submission error:', error);
    res.status(500).json({ success: false, message: 'Failed to save decision.' });
  }
});

const CUSTOM_WITH_TARGETS = `
  SELECT cr.*,
    COALESCE(
      json_agg(
        json_build_object('classId', c.id, 'program', c.program, 'section', c.section)
      ) FILTER (WHERE c.id IS NOT NULL),
      '[]'
    ) AS targets
  FROM custom_requirements cr
  LEFT JOIN custom_requirement_targets crt ON crt.custom_requirement_id = cr.id
  LEFT JOIN instructor_classes c ON c.id = crt.class_id
`;

function toCustomRequirementJson(row) {
  return { ...row, id: Number(row.id), instructor_id: Number(row.instructor_id) };
}

router.get('/custom', async (req, res) => {
  try {
    const result = await pool.query(
      `${CUSTOM_WITH_TARGETS} WHERE cr.instructor_id = $1 GROUP BY cr.id ORDER BY cr.created_at DESC`,
      [req.instructorId],
    );
    res.json({ success: true, requirements: result.rows.map(toCustomRequirementJson) });
  } catch (error) {
    console.error('Get custom requirements error:', error);
    res.status(500).json({ success: false, message: 'Failed to load additional requirements.' });
  }
});

module.exports = router;
