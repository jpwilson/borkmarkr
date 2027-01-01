// bookmarker: hourly, from pg_cron (0024), for what the app and Apple's
// notifications both missed. Authenticated by APPLE_SWEEP_TOKEN, which matches
// the Vault secret apple_sweep_token.
import { handleSweep } from "../_shared/apple-handlers.mjs";

Deno.serve((req: Request): Promise<Response> => handleSweep(req));
