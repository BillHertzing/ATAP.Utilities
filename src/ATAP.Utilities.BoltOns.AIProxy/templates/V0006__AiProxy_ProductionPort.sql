-- AI Proxy Production port (Bill, 2026-12-22, CL-D22-43). V0001-V0005 stay exactly as shipped.
-- Every store carries the row; only a Production tier reads it.
INSERT INTO TierSetting (TierKey, Name, Value) VALUES ('production', 'Port', '50055');
