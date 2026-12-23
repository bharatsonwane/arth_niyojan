/* Members of this tenant with their role. Rebuilt by the migration runner
   whenever this file changes or a numbered migration runs. */
CREATE VIEW active_members AS
SELECT
    u.id AS "userId",
    u.email,
    u."firstName",
    u."lastName",
    r."keyName" AS "roleKeyName",
    r.name AS "roleName"
FROM user_roles_xref x
JOIN main.users u ON u.id = x."userId"
JOIN roles r ON r.id = x."roleId"
WHERE x."isActive" AND NOT x."isArchived" AND NOT u."isArchived";
