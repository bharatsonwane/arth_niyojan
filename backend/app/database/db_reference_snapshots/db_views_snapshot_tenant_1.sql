CREATE VIEW tenant_1.active_members AS
 SELECT u.id AS "userId",
    u.email,
    u."firstName",
    u."lastName",
    r."keyName" AS "roleKeyName",
    r.name AS "roleName"
   FROM ((tenant_1.user_roles_xref x
     JOIN main.users u ON ((u.id = x."userId")))
     JOIN tenant_1.roles r ON ((r.id = x."roleId")))
  WHERE (x."isActive" AND (NOT x."isArchived") AND (NOT u."isArchived"));

