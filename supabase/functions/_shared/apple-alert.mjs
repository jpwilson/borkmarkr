// Tells the owner when purchases need a person. Everything that fails is tried
// again by itself, so an email goes out only for what will not mend itself, at
// most one a day for each cause (`notify` sees to that). No one's details go in.

import { tellOwner } from "./ai-alert.mjs";

const SECRETS = "https://supabase.com/dashboard/project/pcjuxnhqxyfvgagnblzv/functions/secrets";
const WHAT_TO_DO = {
  key: `Apple refused our In-App Purchase key, or it isn't set.\n\nFix: check APPLE_IAP_KEY, APPLE_IAP_KEY_ID and APPLE_IAP_ISSUER_ID at ${SECRETS} against App Store Connect, Users and Access, Integrations, In-App Purchase.`,
  certificate: "Apple's own answer didn't pass our signature check. Apple may have changed its certificates.\n\nFix: look at the log of the function in Supabase, then supabase/functions/_shared/apple.mjs.",
  product: "Someone bought a product the server doesn't know.\n\nFix: add its product ID to PLANS in supabase/functions/_shared/apple.mjs and deploy apple-purchase, apple-notify and apple-sweep.",
  stuck: "Apple's answer about a purchase has failed several times in a row.\n\nFix: in the Supabase SQL editor run: select environment, plan, failures, last_error, check_after from apple_purchases where failures > 0;",
};

export const alertApple = (cause) => cause ? tellOwner({ kind: "apple_down", cause }) : null;

/** The text depends only on the cause, so a caller can't write its own message. */
export function appleDownMail(body) {
  const cause = Object.hasOwn(WHAT_TO_DO, body?.cause) ? body.cause : null;
  return cause && {
    cause,
    subject: `🔴 Bookmarker purchases need you: ${cause}`,
    text: `${WHAT_TO_DO[cause]}\n\nNothing is lost: purchases are kept and tried again every hour. But someone who has paid may not have Pro yet, or may lose it at their next renewal.\n\nYou'll get at most one of these a day for each cause.\n\nSent by the notify function.`,
  };
}
