-- AI Proxy private store, schema version 3: reference rows. Runs after 0001-Tables.sql in its own transaction.
-- The metric catalog is seeded the same in V6. The classified tag namespace is the only namespace AceCommander
-- seeds, so it is the only one the device may mint tags in.

INSERT INTO AceTagNamespace (TagNamespaceId, NamespaceCode, RecordedAtUtc) VALUES
  ('f037455a-ce98-4d9f-8f30-3d8bcc04f6cc', 'aisupervisor-classified', '2026-09-01T00:00:00.0000000Z');

INSERT INTO AISupervisorMetricCatalog (MetricCode, UnitCode, Description, RecordedAtUtc) VALUES
  ('cache_read_tokens', 'tokens', 'Provider-reported cache-read token count.', '2026-09-01T00:00:00.0000000Z'),
  ('cache_write_tokens', 'tokens', 'Provider-reported cache-write token count.', '2026-09-01T00:00:00.0000000Z'),
  ('reasoning_tokens', 'tokens', 'Provider-reported thinking or reasoning token count.', '2026-09-01T00:00:00.0000000Z'),
  ('response_bytes', 'bytes', 'Observed response byte count.', '2026-09-01T00:00:00.0000000Z'),
  ('response_chunks', 'chunks', 'Observed response chunk count.', '2026-09-01T00:00:00.0000000Z'),
  ('tool_tokens', 'tokens', 'Provider-reported tool token count.', '2026-09-01T00:00:00.0000000Z'),
  ('input_tokens', 'tokens', 'Provider input tokens before separately counted cache activity.', '2026-11-24T00:00:00.0000000Z'),
  ('total_tokens', 'tokens', 'Provider-reported total token count.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_5m_tokens', 'tokens', 'Provider cache-write tokens with a five-minute lifetime.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_1h_tokens', 'tokens', 'Provider cache-write tokens with a one-hour lifetime.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_30m_tokens', 'tokens', 'Provider cache-write tokens with a thirty-minute lifetime.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_12h_tokens', 'tokens', 'Provider cache-write tokens with a twelve-hour lifetime.', '2026-11-24T00:00:00.0000000Z');
