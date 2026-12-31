"use strict";
/* The web app's words, in one place. A saved link is a "bookmark"; the
   action is "Bookmark a link"; the button that saves is "Save". No visible
   "bork" (release/web-upscale DESIGN.md rule 6; Scripts/test_ui_words.mjs
   holds the pages to it). Flat on purpose: strings, and functions of a count,
   a tag or a topic path. The brand "bookmarker" and "Bookmark Bay" stay. */
const Words = Object.freeze({
  /** "1 bookmark", "10 bookmarks", "0 bookmarks". */
  noun: (n) => `${n} bookmark${n === 1 ? "" : "s"}`,

  // Creating a bookmark (DESIGN.md §2).
  create: "Bookmark a link",
  submit: "Save",
  search: "Search your bookmarks",
  pastePlaceholder: "Paste a link to bookmark it",
  pasteButton: "Bookmark",
  pasteButtonNarrow: "Add",

  // The save sheet (§5). Its one finishing button says what it does: a link
  // just saved is bookmarked; an open bookmark is done with.
  done: "Done",
  bookmarkDone: "Bookmark",
  statusGuess: "✨ Our guess for this post",
  statusYours: "Your pick",
  statusFiledByYou: "Filed by you",
  statusNotFiled: "Not filed yet. Turn the wheel to pick a topic.",
  tagPlaceholder: "Find or add a tag",
  /** The tag field's three answers to Enter or Add. */
  tagAdded: (tag) => `Added #${tag}`,
  tagSwitchedOn: (tag) => `#${tag} is one of your tags. Switched on.`,
  tagAlreadyOn: (tag) => `#${tag} is already on this save.`,
  notePlaceholder: "Why did you keep this?",
  /** Done's toast: "Saved to AI › Agents". */
  savedTo: (path) => `Saved to ${path}`,

  // Side quests (§6).
  sideQuestLine: "A side quest is for something with an end: a teething baby, a house move, a 10k. What you'll always care about is a topic.",
  sideQuestWhy: "Will it be over one day? Make a side quest. If you will always want it, it is a topic.",
  sideQuestHint: "Something going on now that this helps with. Optional.",
  /** The three steps of "How side quests work": [heading, line]. */
  sideQuestSteps: Object.freeze([
    Object.freeze(["Name what's going on.", "Get through teething, move house, choose a van, run a 10k."]),
    Object.freeze(["Add the bookmarks that help.", "Bring posts from different apps together around it."]),
    Object.freeze(["Turn a save into a next step.", "Write a small action, try it, then come back and tick it off."]),
  ]),
  sideQuests: "Side quests",
  sideQuestStart: "Start a side quest",
  /** The ⓘ button's name, and the popover's heading. */
  sideQuestHelpLabel: "What is a side quest?",
  sideQuestHelpClose: "Got it",
  sideQuestGuideMore: "How side quests work",
  /** The quest dialog's name field: an example, not an instruction. */
  sideQuestTitlePlaceholder: "e.g. Run a faster 10k",
  /** The rail's suggestions: a label of their own, a row line, a button. */
  sideQuestSuggestedLabel: "Suggested from your bookmarks",
  sideQuestSuggestedFrom: (n, topic) => `${n} bookmark${n === 1 ? "" : "s"}${topic ? ` in ${topic}` : ""}`,
  sideQuestSuggestedStart: "Start",
  /** "Start the side quest Run a faster 10k" (the Start button's full name). */
  sideQuestSuggestedStartLabel: (title) => `Start the side quest ${title}`,
  /** A quest's own line: "4 bookmarks · 2 steps left". */
  sideQuestStepsLeft: (n) => `${n} step${n === 1 ? "" : "s"} left`,
  sideQuestJustStarted: "Just started",
  /** The rail with no quests and nothing to suggest: one example row. */
  sideQuestExampleTag: "Example",
  sideQuestExampleTitle: "Run a faster 10k",
  sideQuestExampleMeta: "6 bookmarks",
});
