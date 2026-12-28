# ATAPUtilities legacy 0.1.26 archive (pre-V6 clean baseline)

Archived 2026-11-27 by the Claude Desktop Coordinator on UTAT022, on Bill's direction to replace the
legacy migration set with the V6 clean baseline. These files are the superseded legacy lineage
(database release 0.1.26: V00010-V00220 and their seed CSVs). They are historical evidence only and
must not be included in the active Flyway package.

The V6 baseline (V00010, V00020, V00030-V00034; database release 0.1.28) replaces them. It came from
the Codex package clone codex/database-028-package (commits 5ab6ad0, c9faa68), whose seven files
match the Flyway checksums recorded on UTAT022\EXPWHERTZING / ATAPUtilities. The V6 baseline does not
read the seed CSVs.

The move preserved every archived file byte-for-byte. Original path and SHA-256:

| Original active path | Archived path | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `Database/Flyway/SQL/V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql` | `SQL/V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql` | 64304 | `401313150D8DCD68E86FDE5E51A6B45D6A03F91389C43EAB5206F8F4115EF962` |
| `Database/Flyway/SQL/V00030__Create_AceOutpostContentSummaryPrototype.sql` | `SQL/V00030__Create_AceOutpostContentSummaryPrototype.sql` | 1302 | `98C0018A4A92A1A8095CA329D93706A4B426016C1C42B69BC3F7CFB865B38179` |
| `Database/Flyway/SQL/V00040__Add_PhiloteValidityPeriod_SameIdentity_Key.sql` | `SQL/V00040__Add_PhiloteValidityPeriod_SameIdentity_Key.sql` | 1589 | `85EB6D5FC4DCD72A59EA11186FE561FCECDBC912D64D42D7DE2A69B33AC76D14` |
| `Database/Flyway/SQL/V00050__Create_ATAPUtilities_Tag_Root.sql` | `SQL/V00050__Create_ATAPUtilities_Tag_Root.sql` | 38479 | `3BB2369A24A6A8FE77C8D11A9879D756ECE971CB112752C1A76FBB816F61017F` |
| `Database/Flyway/SQL/V00060__Create_Ace_GatherContent_Submission.sql` | `SQL/V00060__Create_Ace_GatherContent_Submission.sql` | 19440 | `953705FEE9678B532FFF52D780182AA8A7EF3D000DB96873DB9EB58AAAEB46FB` |
| `Database/Flyway/SQL/V00070__Create_Ace_AISupervisor_Telemetry.sql` | `SQL/V00070__Create_Ace_AISupervisor_Telemetry.sql` | 35649 | `887006D66FD6519FFC840552B798BDD159CBDEF322BF82BC418F552CDAF3524C` |
| `Database/Flyway/SQL/V00080__Create_ATAPUtilities_V4_Core_Identity_And_Overlay.sql` | `SQL/V00080__Create_ATAPUtilities_V4_Core_Identity_And_Overlay.sql` | 42098 | `F7BDAA9688D081DCD61E57466AFAD8AEDB1C256F0223BE6C9C8B5C2FE2B01763` |
| `Database/Flyway/SQL/V00090__Create_ATAPUtilities_Tag_Relations_Assignments_And_Rules.sql` | `SQL/V00090__Create_ATAPUtilities_Tag_Relations_Assignments_And_Rules.sql` | 32706 | `34A0EC2A1CE485BECBC0497BD4A726BFEC45CD2DBA7D39E26A753A8A6C594DEB` |
| `Database/Flyway/SQL/V00100__Create_ATAPUtilities_ContentSummary_And_Query.sql` | `SQL/V00100__Create_ATAPUtilities_ContentSummary_And_Query.sql` | 74149 | `0C2CD88699304D7CC9EF10303CFB4900969159A4A2E90B52C2A175AA1C69262C` |
| `Database/Flyway/SQL/V00110__Create_ContentSummary_DAB_Principal_Facade.sql` | `SQL/V00110__Create_ContentSummary_DAB_Principal_Facade.sql` | 31199 | `2AF141C60C16551DE54696B2A9DC20F91D6B6416C029A6B2F80722857FED38B4` |
| `Database/Flyway/SQL/V00120__Add_ContentSummary_Provisioning_And_Correction.sql` | `SQL/V00120__Add_ContentSummary_Provisioning_And_Correction.sql` | 64827 | `5C6C02336F2EA1A4938EE83A02E314C3B939486B0E1EAFEAAEB440CAFA85D18E` |
| `Database/Flyway/SQL/V00130__Create_ContentSummary_Runtime_Query_Boundary.sql` | `SQL/V00130__Create_ContentSummary_Runtime_Query_Boundary.sql` | 5210 | `CACB55C4C1D1ED7598F34BFEB2DF38DFCDF06C681DC358CF990E571A4C54940E` |
| `Database/Flyway/SQL/V00140__Correct_ContentSummary_Runtime_Query_Denials.sql` | `SQL/V00140__Correct_ContentSummary_Runtime_Query_Denials.sql` | 1688 | `D8707B00E8E303BC9735EF6107A2D6D6B990293D456ADE1C407349C73559E5CB` |
| `Database/Flyway/SQL/V00150__Add_AISupervisor_CacheTokens.sql` | `SQL/V00150__Add_AISupervisor_CacheTokens.sql` | 9113 | `2FCDC455AFC41B7CA3EAC584CBF496EC8EB6579F4BE4183CA5DA0757D4B4809C` |
| `Database/Flyway/SQL/V00160__Create_AceCommander_Login_Schema_And_Guest.sql` | `SQL/V00160__Create_AceCommander_Login_Schema_And_Guest.sql` | 9116 | `DDFF8A101221C26EF49B2C27A542B067C449971CD3D8FE178FC7ED1C310001A8` |
| `Database/Flyway/SQL/V00170__Create_ACE_UserInformation_Decrypt_Procedure.sql` | `SQL/V00170__Create_ACE_UserInformation_Decrypt_Procedure.sql` | 6947 | `7EF06E2052238BFC18BB97430E70BB2CCA6E99F63C71F2ECC7F6AF7713A6BB89` |
| `Database/Flyway/SQL/V00180__Create_Organization_Eligibility_Schema.sql` | `SQL/V00180__Create_Organization_Eligibility_Schema.sql` | 12130 | `7E3C794B7642497E933E7556B85E50AEA6A1388E975092D7D0C5816ED575C829` |
| `Database/Flyway/SQL/V00190__Create_ReadOrganizationEligibility_Procedure.sql` | `SQL/V00190__Create_ReadOrganizationEligibility_Procedure.sql` | 5512 | `51E6DEE5A6EDF82EE15674BCDA9B2A14A20C755A3CB6E910021BDBA1E135B6F2` |
| `Database/Flyway/SQL/V00200__Create_Organization_Bootstrap.sql` | `SQL/V00200__Create_Organization_Bootstrap.sql` | 26819 | `07CBDBF635CCC08473348C4C14051D25DFE1E1F5D0D669ADEEE8146D8C583A21` |
| `Database/Flyway/SQL/V00210__Create_ReadOrganizationProject_Procedure.sql` | `SQL/V00210__Create_ReadOrganizationProject_Procedure.sql` | 3799 | `766F0C02571364808D05C4BD76810A2906C8B72E4F68A1C3D9D311066A79F4DB` |
| `Database/Flyway/SQL/V00220__Create_AceCommander_Role.sql` | `SQL/V00220__Create_AceCommander_Role.sql` | 10943 | `3ABC6C2F0AD2C782974E05660D523BD4F80A21BBBAB59D1F37EEF6477E95485E` |
| `Database/Flyway/Data/BuildSet.csv` | `Data/BuildSet.csv` | 119 | `CA97B6AA69CC2B2BB69622EE761FA0D595EEE3D8DB5572DD16270B01990081E8` |
| `Database/Flyway/Data/BuildSetRuleSet.csv` | `Data/BuildSetRuleSet.csv` | 105 | `DCC38392C0F8D2D05EF7B84EB26BA8683E34A73E584189AE01011BE36F5F47C3` |
| `Database/Flyway/Data/Instantiation.csv` | `Data/Instantiation.csv` | 177 | `F1D2A72D19A415E7F2611FF029F0DF3FEF62F332F676F1D06ECF79A3DCC4DCE4` |
| `Database/Flyway/Data/Philote.csv` | `Data/Philote.csv` | 864 | `CCEE1E30F97196A89EF365141DDA59A96222FA3CD1C357966C424DAB2060B4E6` |
| `Database/Flyway/Data/PhiloteValidityPeriod.csv` | `Data/PhiloteValidityPeriod.csv` | 2387 | `FA5EE83E5A9B67307E1BBE1BC38773681FB280F63952678A7F236152271DEF21` |
| `Database/Flyway/Data/Rule.csv` | `Data/Rule.csv` | 464 | `0940A17CB90130F27872902A42878EC0F1C9FAA3A0C9FC2E35C3D80E4A8A9A94` |
| `Database/Flyway/Data/RuleKind.csv` | `Data/RuleKind.csv` | 227 | `116139F784A889D366DB3EB4B2339BA32066E466B106B7BC9E9586C60DDA8A22` |
| `Database/Flyway/Data/RulePrimitive.csv` | `Data/RulePrimitive.csv` | 1945 | `6D89409B591CD6C4E9ED5A7DCB5383DEA732BEED912543F74AAA1616D8E9B501` |
| `Database/Flyway/Data/RulePrimitiveInput.csv` | `Data/RulePrimitiveInput.csv` | 3281 | `1532793D007C42576A009B686DCDC2F919F2BAADABF379CEBABEC813D228F525` |
| `Database/Flyway/Data/RuleSet.csv` | `Data/RuleSet.csv` | 117 | `2B55A3A3FBDD13565ABC817A5CCAC39A32D02FD684CED303A76F260BB97984AE` |
| `Database/Flyway/Data/RuleSetRule.csv` | `Data/RuleSetRule.csv` | 177 | `E7DE6A6655D2F47739CE649544461FD4AE0A7F42A49505576A381D18565EAAB8` |
