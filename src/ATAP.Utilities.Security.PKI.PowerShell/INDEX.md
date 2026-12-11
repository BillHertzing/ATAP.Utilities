# ATAP.Utilities.Security.PKI.PowerShell Index

module: ATAP.Utilities.Security.PKI.PowerShell
functional-area: Secrets & Security
family-parent: ATAP.Utilities.Security.Powershell
sibling: ATAP.Utilities.Security.Secrets.PowerShell

## Contents

- [ReadMe](ReadMe.md)
- [PKI for a new organization](Documentation/PKIForNewOrg.md)
- [Release notes](ReleaseNotes.md)
- [PKI with revocation: design record](Documentation/PkiWithCrl/ReadMe.md)
- [PKI with revocation: step records](Documentation/PkiWithCrl/StepRecords/ReadMe.md) - historical one-time ceremony scripts, not module code
- `CertificateRequestConfigurations/AUdefault.cnf` - flat-root profiles, kept until the old roots retire
- `CertificateRequestConfigurations/PkiCaTemplate.cnf` - two-tier template (root and issuing roles, CDP and AIA tokens, `crl_ext`)
- `public/` - exported commands, including two-tier CA configuration and subordinate-CA signing, PKCS#12 creation, multi-host trust, Windows code-signing issuance, and the CRL operations functions (see [ReadMe: CRL operations](ReadMe.md#crl-operations-0111))
- `private/` - OpenSSL, validity, settings, transient-passphrase, certificate-install, restricted-ACL, and private-key ACL helpers
- `tests/Unit/` - module, security, file, issuance, two-tier hierarchy (disposable OpenSSL CAs), and compatibility contracts
