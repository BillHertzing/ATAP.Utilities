# AI Proxy capture consent

With capture enabled in the BoltOn configuration for the running tier, AI Proxy observes supported conversation routes used by authenticated clients. AI Proxy stores the sanitized text of the last user turn and structured exchange, attempt, usage, and metric data in its private SQLite store. Ace Outpost sends the canonical projection to Ace Commander. Sanitization removes recognized sensitive patterns. The remaining prompt may still contain information supplied by the user.

AI Proxy does not persist raw request or response bodies, headers, cookies, credentials, or provider response identifiers. Authentication, startup probes, telemetry, opaque tunnels, denied routes, and other non-conversation traffic are excluded.

The retention policy sets 90 days for sanitized prompts and tags and 400 days for exchange metadata. Local records remain in the private host file after delivery. The host applies changes to opt-in and consent at the next activation. Ace Outpost may finish sending batches it already accepted while consent was active.
