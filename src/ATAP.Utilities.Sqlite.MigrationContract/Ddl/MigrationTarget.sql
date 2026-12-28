CREATE TABLE MigrationTarget (
  TargetKey          INTEGER NOT NULL PRIMARY KEY CHECK (TargetKey = 1),
  FileRole           TEXT    NOT NULL CHECK (FileRole IN ('CoreHost', 'BoltOnStore')),
  ComponentCode      TEXT    NOT NULL,
  FileName           TEXT    NOT NULL,   -- the bare file name: privateData.file, or AceOutpost.Host.sqlite
  CreatedAtUtc       TEXT    NOT NULL,
  CreatedByOperation TEXT    NOT NULL
) STRICT