/*
  V00059: remove an unused procedure (SC-0649).

  Removes Ace.ReadOrganizationUserDirectory (V00052) and, with it, its one grant to AceCommander. AceCommander has had no
  caller since the user tabs left Primitives Tables (0.1.39). No table or data changes.
  63606 is the migration precondition only: the procedure is missing, or another database object still uses it.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.ReadOrganizationUserDirectory', N'P') IS NULL
   OR EXISTS (SELECT 1 FROM sys.sql_expression_dependencies
              WHERE referenced_entity_name = N'ReadOrganizationUserDirectory' AND referenced_schema_name = N'Ace')
    THROW 63606, N'This migration requires V00052, and no other object may use Ace.ReadOrganizationUserDirectory.', 1;
DROP PROCEDURE [Ace].[ReadOrganizationUserDirectory];
GO