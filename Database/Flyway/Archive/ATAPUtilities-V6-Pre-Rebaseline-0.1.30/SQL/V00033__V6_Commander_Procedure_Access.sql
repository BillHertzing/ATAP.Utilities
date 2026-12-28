IF DATABASE_PRINCIPAL_ID(N'AceCommander') IS NULL
    CREATE ROLE [AceCommander] AUTHORIZATION [dbo];
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name=N'AceCommander'
    AND type='R' AND owning_principal_id=DATABASE_PRINCIPAL_ID(N'dbo'))
    THROW 51420, 'Unexpected Commander database role.', 1;
GRANT EXECUTE ON OBJECT::[ATAPUtilities].[ReadAceCommanderDatabaseBinding] TO [AceCommander];
GRANT EXECUTE ON OBJECT::[ATAPUtilities].[ReadAceCommanderRuleKinds] TO [AceCommander];
GO
CREATE ROLE [AceCommanderAuthentication] AUTHORIZATION [dbo];
GRANT EXECUTE ON OBJECT::AceAuth.VerifySignIn TO AceCommanderAuthentication;
GRANT EXECUTE ON OBJECT::Ace.ReadOrganizationEligibility TO AceCommanderAuthentication;
