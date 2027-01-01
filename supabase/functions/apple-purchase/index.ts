// bookmarker: the app says "I bought this". Body {jws, move?}, signed-in only.
// Answers {status: "active"|"inactive"|"other_account", plan: my_plan()}.
// The app finishes its StoreKit transaction only on a 200. 503 means the
// purchase is real but not confirmed yet: leave it unfinished and try again.
// With move:true, "other_account" means it was already moved in the last day.
import { handlePurchase } from "../_shared/apple-handlers.mjs";

Deno.serve((req: Request): Promise<Response> => handlePurchase(req));
