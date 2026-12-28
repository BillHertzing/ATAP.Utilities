CREATE TABLE MigrationHistory (
  InstalledRank     INTEGER NOT NULL PRIMARY KEY CHECK (InstalledRank >= 1),
  Version           TEXT    NOT NULL UNIQUE CHECK (length(Version) = 4 AND Version NOT GLOB '*[^0-9]*'),
  Description       TEXT    NOT NULL CHECK (length(Description) BETWEEN 1 AND 128),
  Kind              TEXT    NOT NULL CHECK (Kind IN ('Schema', 'Seed')),
  ScriptName        TEXT    NOT NULL UNIQUE,
  ScriptSha256      TEXT    NOT NULL CHECK (length(ScriptSha256) = 64 AND ScriptSha256 NOT GLOB '*[^0-9A-F]*'),
  ComponentCode     TEXT    NOT NULL,   -- product code that owns the file
  ComponentVersion  TEXT    NOT NULL,   -- the release whose package supplied the script
  SidecarPublisher  TEXT    NOT NULL,
  SidecarVersion    TEXT    NOT NULL,
  InstallerVersion  TEXT    NOT NULL,
  OperationId       TEXT    NOT NULL,   -- the Installer operation (journal) that applied it
  InstalledBySid    TEXT    NOT NULL,   -- the operator account's SID; no names, nothing personal beyond the SID
  InstalledAtUtc    TEXT    NOT NULL,   -- yyyy-MM-ddTHH:mm:ss.fffffffZ
  ExecutionMs       INTEGER NOT NULL CHECK (ExecutionMs >= 0)
) STRICT