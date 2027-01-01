// bookmarker: Apple's App Store Server Notifications, version 2. Body
// {signedPayload}. No JWT (config.toml): Apple's signature is the credential.
// 200 means dealt with. Anything else makes Apple send it again.
import { handleNotify } from "../_shared/apple-handlers.mjs";

Deno.serve((req: Request): Promise<Response> => handleNotify(req));
