-- AI Proxy tier ports moved inside the administered exclusion 50000-50059 (Bill, decision A21, 2026-12-09).
-- V0002 (development) and V0003 (experimental, integration, qa) stay as shipped; this script moves each row forward.
-- Production keeps 50055 and has no TierSetting row.
UPDATE TierSetting SET Value = '50056' WHERE TierKey = 'experimental' AND Name = 'Port';
UPDATE TierSetting SET Value = '50057' WHERE TierKey = 'development' AND Name = 'Port';
UPDATE TierSetting SET Value = '50058' WHERE TierKey = 'integration' AND Name = 'Port';
UPDATE TierSetting SET Value = '50059' WHERE TierKey = 'qa' AND Name = 'Port';
