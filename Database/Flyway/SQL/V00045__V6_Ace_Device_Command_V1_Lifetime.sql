/*
  V00045 - Limit version 1 device command kinds to 24 hours (H13).

  V00042 already seeds the three version 1 kinds at 86400 seconds. The enqueue
  procedure uses each kind's configured limits. A trusted CHECK now enforces
  the upper bound across existing and future version 1 kinds. Other versions
  keep their own limits, and previously stored commands are unchanged.
*/
ALTER TABLE [Ace].[DeviceCommandKind] WITH CHECK
ADD CONSTRAINT [CK_Ace_DeviceCommandKind_V1_MaximumLifetime]
    CHECK ([CommandVersion] <> 1 OR [MaximumLifetimeSeconds] <= 86400);
