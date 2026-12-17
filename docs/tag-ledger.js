"use strict";
/* Port of Core/QuickFile/TagLedger.swift: honest tags. Every tag on the
 * filing panel, where it came from, whether it is on, and whether the person
 * has touched it. Held to the Swift by Scripts/test_filing_sections.mjs over
 * Scripts/fixtures/filing_sections_cases.json. Pure: no DOM, no network.
 *
 * Origins (a tag offered by more than one source keeps the strongest:
 * existing, then person, then post, then guesser):
 *   "existing"         the save had it when the panel opened
 *   "post"             from the post itself whatever its topic: its own
 *                      hashtags and the AI's tags
 *   {guesser: topicID} the on-device guesser's tags for one topic
 *   "person"           typed in the tag field, or a library chip clicked
 *
 * Rules:
 * - Only "post" tags and the selected topic's guesser tags switch on by
 *   themselves, and only when they arrive before the person changed anything.
 *   Later ones are offered (✨) but held off until the person switches them on.
 * - When the selected topic changes, every untouched, unheld guesser tag is on
 *   exactly when its topic is the selected one.
 * - "existing" and "person" tags, and any tag the person switched or typed,
 *   are never changed by the app.
 *
 * Tags are keyed trimmed and lowercased. The panel keeps one ledger per sheet
 * (TagLedger.make), writes `on` to the save, and redraws from `entries`.
 * Needs FilingOrder (docs/filing-order.js) for the tag field's rules: looked
 * up at call time in the browser, required in node.
 */
const TagLedger = (() => {

  const order = () => (typeof FilingOrder === "object" && FilingOrder) ? FilingOrder
    : (typeof require === "function" ? require("./filing-order.js").FilingOrder : globalThis.FilingOrder);

  /* "existing" | "post" | "person" | {guesser} → {kind, topic}. */
  function readOrigin(origin) {
    if (origin && typeof origin === "object" && "guesser" in origin) return { kind: "guesser", topic: origin.guesser ?? null };
    if (origin === "existing" || origin === "post" || origin === "person") return { kind: origin, topic: null };
    throw new TypeError(`TagLedger: unknown origin ${JSON.stringify(origin)}`);
  }
  const writeOrigin = (o) => (o.kind === "guesser" ? { guesser: o.topic } : o.kind);
  const STRENGTH = { existing: 3, person: 2, post: 1, guesser: 0 };

  /** Trimmed and lowercased; null when empty (TagLedger.clean). */
  function clean(raw) {
    const tag = order().key(raw);
    return tag ? tag : null;
  }

  /** A new ledger: the save's own tags (`existing`, on) and the topic the
      panel opens on (`selected`; null for "Not filed yet"). */
  function make({ existing = [], selected = null } = {}) {
    let entries = [];
    let current = selected ?? null;
    let anyChange = false;

    const indexOf = (tag) => entries.findIndex((e) => e.tag === tag);
    for (const raw of existing || []) {
      const tag = clean(raw);
      if (!tag || indexOf(tag) >= 0) continue;
      entries.push({ tag, origin: { kind: "existing", topic: null }, on: true, touched: false, held: false, wasOn: true });
    }

    const onList = () => entries.filter((e) => e.on).map((e) => e.tag);
    const sameList = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
    const wantsOn = (o) => o.kind === "post" || (o.kind === "guesser" && o.topic === current);

    const ledger = {
      /** The tags that are on, in arrival order: what gets written. */
      get on() { return onList(); },
      /** Tags that were on during this sheet and are off now. A tag only
          ever offered is not in it. */
      get removed() { return entries.filter((e) => e.wasOn && !e.on).map((e) => e.tag); },
      /** The ✨ group: "post" tags and the selected topic's guesser tags,
          on or off. Another topic's guesser tags are not offered. */
      get suggested() {
        return entries.filter((e) => e.origin.kind === "post" || (e.origin.kind === "guesser" && e.origin.topic === current)).map((e) => e.tag);
      },
      /** Tags a person would call theirs: the save's and typed ones. */
      get yours() { return entries.filter((e) => e.origin.kind === "existing" || e.origin.kind === "person").map((e) => e.tag); },
      /** Every tag in arrival order: [{tag, origin, on, touched, held, wasOn}] (copies). */
      get entries() { return entries.map((e) => ({ ...e, origin: writeOrigin(e.origin) })); },
      /** The selected topic id, or null. */
      get selected() { return current; },
      /** The person changed something; late tags are held off from now on. */
      get anyChange() { return anyChange; },

      /** One tag's entry (copy), or null. */
      entry(raw) {
        const tag = clean(raw);
        const i = tag ? indexOf(tag) : -1;
        return i < 0 ? null : { ...entries[i], origin: writeOrigin(entries[i].origin) };
      },
      isOn(raw) {
        const tag = clean(raw);
        const i = tag ? indexOf(tag) : -1;
        return i >= 0 && entries[i].on;
      },
      /** Put there by the app, not the person: wears the ✨. */
      isAutomatic(raw) {
        const tag = clean(raw);
        const i = tag ? indexOf(tag) : -1;
        if (i < 0 || entries[i].touched) return false;
        return entries[i].origin.kind === "post" || entries[i].origin.kind === "guesser";
      },

      /** Tags from a source. "post" tags switch on, and {guesser: t} ones
          when t is selected, but only before any change and when `switchOn`
          (false offers without switching on, e.g. opening a saved bookmark);
          otherwise they are held off. Site names and empty tags are dropped.
          → true when `on` changed, so the host writes. */
      offer(tags, origin, { switchOn = true } = {}) {
        const o = readOrigin(origin);
        const before = onList();
        const allowed = switchOn && !anyChange;
        for (const raw of tags || []) {
          const tag = clean(raw);
          if (!tag || order().isSiteName(tag)) continue;
          const wanted = allowed && wantsOn(o);
          const i = indexOf(tag);
          if (i >= 0) {
            const e = entries[i];
            if (e.touched || !(STRENGTH[o.kind] > STRENGTH[e.origin.kind])) continue;
            e.origin = o;
            if (wanted && !e.held && !e.on) { e.on = true; e.wasOn = true; }
          } else {
            entries.push({ tag, origin: o, on: wanted, touched: false, held: !allowed, wasOn: wanted });
          }
        }
        return !sameList(onList(), before);
      },

      /** The guesser's tags for every topic at once ({topicID: [tags]}),
          topics in code-point order of id so arrival order is stable.
          → true when `on` changed. */
      offerByTopic(byTopic, { switchOn = true } = {}) {
        let changed = false;
        for (const topic of Object.keys(byTopic || {}).sort(order().compare)) {
          if (ledger.offer(byTopic[topic] || [], { guesser: topic }, { switchOn })) changed = true;
        }
        return changed;
      },

      /** The wheel settled on another topic (null: "Not filed yet"). Applies
          the guesser rule; counts as a change when `byPerson`.
          → true when `on` changed. */
      selectionChanged(topic, { byPerson = true } = {}) {
        if (byPerson) anyChange = true;
        current = topic ?? null;
        const before = onList();
        for (const e of entries) {
          if (e.origin.kind !== "guesser" || e.touched || e.held) continue;
          const want = e.origin.topic === current;
          if (e.on !== want) {
            e.on = want;
            if (want) e.wasOn = true;
          }
        }
        return !sameList(onList(), before);
      },

      /** Something other than a tag changed (subtopic, title, note). */
      noteChange() { anyChange = true; },

      /** A chip clicked: on ↔ off, and the tag is the person's from now on.
          A tag the ledger doesn't hold (a library chip) joins as "person", on. */
      toggle(raw) {
        const tag = clean(raw);
        if (!tag) return;
        anyChange = true;
        const i = indexOf(tag);
        if (i >= 0) {
          const e = entries[i];
          e.on = !e.on;
          e.touched = true;
          if (e.on) e.wasOn = true;
        } else {
          entries.push({ tag, origin: { kind: "person", topic: null }, on: true, touched: true, held: false, wasOn: true });
        }
      },

      /** Enter or Add in the tag field: classifies what was typed
          (FilingOrder.tagEntry) and applies it. `library` is every tag you
          have (an array or a Set, keyed lowercased). A ✨ tag that is off and
          not in your library is "added", and switches on in place.
          → {kind: "added"|"switchedOn"|"alreadyOn"|"empty", tag, message} */
      enter(raw, library = []) {
        const lib = library instanceof Set ? library : new Set(library || []);
        const yours = new Set(ledger.yours);
        const result = order().tagEntry(raw, (t) => ledger.isOn(t), (t) => lib.has(t) || yours.has(t));
        if (result.kind === "added" || result.kind === "switchedOn") {
          anyChange = true;
          const i = indexOf(result.tag);
          if (i >= 0) {
            Object.assign(entries[i], { on: true, touched: true, wasOn: true });
          } else {
            entries.push({ tag: result.tag, origin: { kind: "person", topic: null }, on: true, touched: true, held: false, wasOn: true });
          }
        }
        return result;
      },

      /** An independent copy (the Swift is a value type): for Undo. */
      clone() {
        const copy = make({ selected: current });
        copy._restore(entries.map((e) => ({ ...e, origin: { ...e.origin } })), anyChange);
        return copy;
      },
      _restore(list, change) { entries = list; anyChange = change; },
    };
    return ledger;
  }

  return Object.freeze({
    make,
    /** The tag field's three lines, word for word as the iPhone's (FilingOrder.MESSAGES). */
    get MESSAGES() { return order().MESSAGES; },
    clean,
  });
})();

if (typeof globalThis === "object") globalThis.TagLedger = TagLedger;
if (typeof module === "object" && module.exports) module.exports = { TagLedger };
