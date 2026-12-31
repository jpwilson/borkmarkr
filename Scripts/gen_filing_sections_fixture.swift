import Foundation

/// Writes (or checks) `Scripts/fixtures/filing_sections_cases.json`: what the
/// iPhone's filing-screen rules answer for a fixed set of cases.
/// `TagLedger` (sequences of offers, topic changes, toggles and tag-field
/// entries, with the state after every step), `FilingOrder` (the Subtopics
/// and Tags rails, preselection, the tag field's outcomes and their words,
/// the tag library, the search, `RailOrder`, `postSubtopics`) and
/// `QuickFileWheelList` (recent topics, the wheel's list).
/// `Scripts/test_filing_sections.mjs` holds the web's `docs/tag-ledger.js`
/// and `docs/filing-order.js` to it.
///
/// The cases live here, not in the JSON: the file is rewritten whole. From
/// the repo root (the file list is the workflow's):
/// `swiftc -parse-as-library -o /tmp/filing-sections Core/Platform.swift Core/TagRecency.swift Core/Taxonomy.swift Core/Categorizer.swift Core/FilingSuggest.swift Core/FilingMemory.swift Core/TopicPickerQuery.swift Core/QuickFile/QuickFileRefine.swift Core/QuickFile/QuickFileCopy.swift Core/QuickFile/FilingOrder.swift Core/QuickFile/TagLedger.swift Core/QuickFile/QuickFileWheel.swift Core/QuickFile/QuickFileWheelList.swift Scripts/gen_filing_sections_fixture.swift`
/// `/tmp/filing-sections --write Scripts/fixtures/filing_sections_cases.json`
/// `/tmp/filing-sections --check Scripts/fixtures/filing_sections_cases.json` (CI: exits 1 when the committed file is stale)
@main
enum FilingSectionsFixture {

    typealias JSON = [String: Any]
    static let nowSeconds = 1_800_000_000
    static var now: Date { Date(timeIntervalSince1970: TimeInterval(nowSeconds)) }

    static func main() {
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--write"), args.count > flag + 1 {
            let data = generate()
            do { try data.write(to: URL(fileURLWithPath: args[flag + 1])) } catch { print("can't write: \(error)"); exit(1) }
            print("wrote \(args[flag + 1]) (\(caseCount) cases)")
        } else if let flag = args.firstIndex(of: "--check"), args.count > flag + 1 {
            let data = generate()
            let committed = (try? Data(contentsOf: URL(fileURLWithPath: args[flag + 1]))) ?? Data()
            if committed == data {
                print("ok   \(args[flag + 1]) is what the Swift answers (\(caseCount) cases)")
            } else {
                print("FAIL \(args[flag + 1]) differs from what the Swift answers now. Regenerate it with --write and run node Scripts/test_filing_sections.mjs.")
                exit(1)
            }
        } else {
            print("usage: filing-sections --write|--check Scripts/fixtures/filing_sections_cases.json")
            exit(2)
        }
    }

    static var caseCount = 0

    // MARK: - JSON helpers

    static func orNull(_ value: Any?) -> Any { value ?? NSNull() }

    static func originJSON(_ origin: TagLedger.Origin) -> Any {
        switch origin {
        case .existing: return "existing"
        case .post: return "post"
        case .person: return "person"
        case .guesser(let topic): return ["guesser": topic]
        }
    }

    static func origin(_ raw: Any) -> TagLedger.Origin {
        if let s = raw as? String {
            switch s {
            case "existing": return .existing
            case "post": return .post
            case "person": return .person
            default: fatalError("unknown origin \(s)")
            }
        }
        if let d = raw as? [String: String], let topic = d["guesser"] { return .guesser(topic) }
        fatalError("unknown origin \(raw)")
    }

    static func outcomeJSON(_ o: TagEntryOutcome) -> JSON {
        let kind: String
        switch o {
        case .added: kind = "added"
        case .switchedOn: kind = "switchedOn"
        case .alreadyOn: kind = "alreadyOn"
        case .empty: kind = "empty"
        }
        return ["kind": kind, "tag": orNull(o.tag), "message": orNull(o.message)]
    }

    static func groupName(_ g: FilingOrder.TagChip.Group) -> String {
        switch g {
        case .on: return "on"
        case .suggested: return "suggested"
        case .recent: return "recent"
        case .library: return "library"
        }
    }

    static func tagChipJSON(_ c: FilingOrder.TagChip) -> JSON {
        ["tag": c.tag, "isOn": c.isOn, "sparkle": c.sparkle, "group": groupName(c.group)]
    }

    static func wheelJSON(_ e: WheelEntry) -> JSON {
        let mark: String
        switch e.mark {
        case .guess: mark = "guess"
        case .yours: mark = "yours"
        case .none: mark = "none"
        }
        return ["topicID": orNull(e.item.topicID), "mark": mark]
    }

    static func leadJSON(_ lead: QuickFileWheelList.Lead) -> JSON {
        switch lead {
        case .guess(let id): return ["kind": "guess", "topicID": id]
        case .yours(let id): return ["kind": "yours", "topicID": id]
        case .unfiled: return ["kind": "unfiled", "topicID": NSNull()]
        }
    }

    static func lead(_ raw: JSON) -> QuickFileWheelList.Lead {
        switch raw["kind"] as! String {
        case "guess": return .guess(raw["topicID"] as! String)
        case "yours": return .yours(raw["topicID"] as! String)
        default: return .unfiled
        }
    }

    /// `[categoryID, subcategory or null, hours ago]` → a memory as of `now`.
    static func memory(_ filings: [[Any]]) -> FilingMemory {
        FilingMemory.build(from: filings.map { f in
            FilingHistoryItem(categoryID: f[0] as! String, subcategory: f[1] as? String, creator: nil, domain: nil,
                              at: now.addingTimeInterval(-Double(f[2] as! Int) * 3600))
        }, now: now)
    }

    static func topics(_ c: JSON) -> [Topic] {
        let extra = (c["extraTopics"] as? [JSON] ?? []).map {
            Topic(id: $0["id"] as! String, name: $0["name"] as! String, hue: 10, subs: [])
        }
        return Taxonomy.all + extra
    }

    // MARK: - TagLedger

    static func ledgerState(_ l: TagLedger, probes: [String]) -> JSON {
        var probe: JSON = [:]
        for raw in probes {
            probe[raw] = ["isOn": l.isOn(raw), "isAutomatic": l.isAutomatic(raw),
                          "origin": orNull(l.entry(raw).map { originJSON($0.origin) })]
        }
        return [
            "on": l.on,
            "removed": l.removed,
            "suggested": l.suggested,
            "yours": l.yours,
            "automatic": l.entries.map(\.tag).filter { l.isAutomatic($0) },
            "selected": orNull(l.selected),
            "anyChange": l.anyChange,
            "entries": l.entries.map { e -> JSON in
                ["tag": e.tag, "origin": originJSON(e.origin), "on": e.on, "touched": e.touched,
                 "held": e.held, "wasOn": e.wasOn]
            },
            "probes": probe,
        ]
    }

    static func runLedger(_ c: JSON) -> JSON {
        var l = TagLedger(existing: c["existing"] as? [String] ?? [], selected: c["selected"] as? String)
        let probes = c["probes"] as? [String] ?? []
        var states: [JSON] = []
        for step in c["steps"] as! [JSON] {
            var result: Any = NSNull()
            let switchOn = step["switchOn"] as? Bool ?? true
            switch step["op"] as! String {
            case "offer":
                result = l.offer(step["tags"] as! [String], origin: origin(step["origin"]!), switchOn: switchOn)
            case "offerByTopic":
                result = l.offer(byTopic: step["byTopic"] as! [String: [String]], switchOn: switchOn)
            case "select":
                result = l.selectionChanged(to: step["topic"] as? String, byPerson: step["byPerson"] as? Bool ?? true)
            case "noteChange":
                l.noteChange()
            case "toggle":
                l.toggle(step["tag"] as! String)
            case "enter":
                result = outcomeJSON(l.enter(step["raw"] as! String, library: Set(step["library"] as? [String] ?? [])))
            default:
                fatalError("unknown op \(step)")
            }
            var state = ledgerState(l, probes: probes)
            state["result"] = result
            states.append(state)
        }
        return ["initial": ledgerState(TagLedger(existing: c["existing"] as? [String] ?? [], selected: c["selected"] as? String), probes: probes),
                "steps": states]
    }

    static let ledgerCases: [JSON] = [
        // FLOWS.md A6, as TagLedgerTests: a GPT post that also says "cycling".
        ["name": "automatic tags follow the topic: cycling on a GPT post", "selected": "ai", "probes": ["cycling", "prompting"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["sports": ["cycling"], "ai": ["prompting"]]],
            ["op": "select", "topic": "sports"],
            ["op": "select", "topic": "ai"],
            ["op": "select", "topic": NSNull()],
         ]],
        ["name": "the post's own hashtags stay whatever the topic", "selected": "ai", "probes": ["cycling", "gravel"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["sports": ["cycling"]]],
            ["op": "offer", "tags": ["cycling", "gravel"], "origin": "post"],
            ["op": "select", "topic": "fitness"],
         ]],
        ["name": "a touched tag is never changed again", "selected": "sports", "probes": ["cycling", "prompting"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["sports": ["cycling"], "ai": ["prompting"]]],
            ["op": "toggle", "tag": "cycling"],
            ["op": "toggle", "tag": "cycling"],
            ["op": "select", "topic": "ai"],
            ["op": "toggle", "tag": "prompting"],
            ["op": "select", "topic": "sports"],
            ["op": "select", "topic": "ai"],
         ]],
        ["name": "an automatic tag switched off by hand stays off when its topic comes back", "selected": "fitness", "probes": ["mobility"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["fitness": ["mobility"]]],
            ["op": "toggle", "tag": "Mobility"],
            ["op": "select", "topic": "ai"],
            ["op": "select", "topic": "fitness"],
         ]],
        ["name": "existing and typed tags are never removed", "existing": ["Mine", "cycling"], "selected": "ai", "probes": ["cycling", "f1"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["sports": ["cycling", "f1"]]],
            ["op": "enter", "raw": "zzone", "library": [String]()],
            ["op": "select", "topic": "fitness"],
            ["op": "select", "topic": "sports"],
            ["op": "select", "topic": "ai"],
         ]],
        ["name": "tags that arrive after a change are offered but left off", "selected": "health", "probes": ["insomnia", "melatonin"],
         "steps": [
            ["op": "offer", "tags": ["sleep"], "origin": "post"],
            ["op": "noteChange"],
            ["op": "offer", "tags": ["melatonin"], "origin": "post"],
            ["op": "offerByTopic", "byTopic": ["health": ["insomnia"]]],
            ["op": "select", "topic": "fitness"],
            ["op": "select", "topic": "health"],
            ["op": "toggle", "tag": "insomnia"],
         ]],
        ["name": "editing a save: offered without switching on", "existing": ["old"], "selected": "ai", "probes": ["new"],
         "steps": [
            ["op": "offer", "tags": ["new"], "origin": "post", "switchOn": false],
            ["op": "offerByTopic", "byTopic": ["ai": ["agents"]], "switchOn": false],
            ["op": "select", "topic": "sports"],
            ["op": "select", "topic": "ai"],
         ]],
        ["name": "the tag field on the ledger: every outcome", "existing": ["hips"], "selected": "fitness", "probes": ["desk", "daily"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["fitness": ["daily"]]],
            ["op": "noteChange"],
            ["op": "offer", "tags": ["desk"], "origin": "post"],
            ["op": "enter", "raw": "zzone", "library": ["ankles"]],
            ["op": "enter", "raw": "Ankles", "library": ["ankles"]],
            ["op": "enter", "raw": "#hips", "library": [String]()],
            ["op": "enter", "raw": "daily", "library": [String]()],
            ["op": "enter", "raw": "desk", "library": [String]()],
            ["op": "enter", "raw": "zzone", "library": [String]()],
            ["op": "enter", "raw": "   ", "library": [String]()],
         ]],
        ["name": "site names are never offered", "selected": "ai", "probes": ["tiktok", "x"],
         "steps": [
            ["op": "offer", "tags": ["tiktok", "prompting", "X", "x.com", "YouTube Shorts", "Twitter (formerly)", "web"], "origin": "post"],
            ["op": "offerByTopic", "byTopic": ["ai": ["Instagram", "agents"]]],
         ]],
        ["name": "adding a tag that is in the library switches it on", "selected": "fitness", "probes": ["Run Club"],
         "steps": [
            ["op": "enter", "raw": "#Run Club", "library": ["run club", "hills"]],
            ["op": "enter", "raw": "run   club", "library": ["run club", "hills"]],
         ]],
        ["name": "adding a tag already on", "existing": ["Zone 2"], "selected": "fitness", "probes": ["zone 2"],
         "steps": [
            ["op": "enter", "raw": "  ZONE 2 ", "library": ["zone 2"]],
            ["op": "enter", "raw": "#zone #2", "library": [String]()],
         ]],
        ["name": "names with spaces, capitals and # are cleaned", "selected": NSNull(), "probes": ["morning run", " Morning Run ", "#morning run"],
         "steps": [
            ["op": "enter", "raw": "  #Morning   Run  ", "library": [String]()],
            ["op": "enter", "raw": "##MORNING\tRUN", "library": [String]()],
            ["op": "enter", "raw": "#", "library": [String]()],
            ["op": "enter", "raw": "a very long tag name that goes past thirty characters", "library": [String]()],
            ["op": "toggle", "tag": " Morning Run "],
         ]],
        ["name": "a library chip clicked joins as yours, on", "selected": "ai", "probes": ["agents", "rag"],
         "steps": [
            ["op": "toggle", "tag": "Agents"],
            ["op": "offer", "tags": ["agents"], "origin": "post"],
            ["op": "toggle", "tag": "agents"],
            ["op": "toggle", "tag": "   "],
         ]],
        ["name": "the strongest origin wins and an untouched tag upgrades", "selected": "ai", "probes": ["prompting"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["sports": ["prompting"]]],
            ["op": "offer", "tags": ["prompting"], "origin": "post"],
            ["op": "offer", "tags": ["prompting"], "origin": ["guesser": "ai"]],
            ["op": "offer", "tags": ["prompting"], "origin": "person"],
            ["op": "select", "topic": "sports"],
         ]],
        ["name": "a guesser tag of another topic is upgraded by the post and switches on", "selected": "ai", "probes": ["cycling"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["sports": ["cycling"]]],
            ["op": "offer", "tags": ["Cycling"], "origin": "post"],
         ]],
        ["name": "a held tag is not switched on by a later upgrade", "selected": "ai", "probes": ["agents"],
         "steps": [
            ["op": "noteChange"],
            ["op": "offerByTopic", "byTopic": ["ai": ["agents"]]],
            ["op": "offer", "tags": ["agents"], "origin": "post", "switchOn": true],
         ]],
        ["name": "a selection by the app is not a change", "selected": NSNull(), "probes": ["agents", "sleep"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["ai": ["agents"], "health": ["sleep"]]],
            ["op": "select", "topic": "ai", "byPerson": false],
            ["op": "offer", "tags": ["rag"], "origin": ["guesser": "ai"]],
            ["op": "select", "topic": "health"],
            ["op": "offer", "tags": ["naps"], "origin": ["guesser": "health"]],
         ]],
        ["name": "byTopic arrives in code-point order of topic id", "selected": "Zed", "probes": [String](),
         "steps": [
            ["op": "offerByTopic", "byTopic": ["zed": ["z1"], "Zed": ["z2"], "ai": ["a1"], "custom-b": ["b1"]]],
            ["op": "select", "topic": "ai"],
         ]],
        ["name": "duplicate and blank existing tags", "existing": ["Hips", " hips ", "", "  ", "HIPS", "Desk"], "selected": "fitness", "probes": ["hips"],
         "steps": [
            ["op": "toggle", "tag": "HIPS"],
            ["op": "toggle", "tag": "hips"],
            ["op": "toggle", "tag": "desk"],
         ]],
        ["name": "a ✨ tag new to your library is added in place", "selected": "health", "probes": ["sleep"],
         "steps": [
            ["op": "noteChange"],
            ["op": "offer", "tags": ["sleep"], "origin": "post"],
            ["op": "enter", "raw": "Sleep", "library": [String]()],
            ["op": "select", "topic": "ai"],
         ]],
        ["name": "a switched-off existing tag is removed and back on is not", "existing": ["keep", "drop"], "selected": "ai", "probes": ["drop"],
         "steps": [
            ["op": "toggle", "tag": "drop"],
            ["op": "toggle", "tag": "keep"],
            ["op": "toggle", "tag": "keep"],
            ["op": "enter", "raw": "drop", "library": [String]()],
         ]],
        ["name": "spinning through topics and back to Not filed", "selected": NSNull(), "probes": ["agents", "sleep", "cycling"],
         "steps": [
            ["op": "offerByTopic", "byTopic": ["ai": ["agents"], "health": ["sleep"], "sports": ["cycling", "agents"]]],
            ["op": "select", "topic": "ai"],
            ["op": "select", "topic": "sports"],
            ["op": "select", "topic": "health"],
            ["op": "select", "topic": NSNull()],
         ]],
        ["name": "a typed tag that the guesser offers later keeps the person's origin", "selected": "ai", "probes": ["agents"],
         "steps": [
            ["op": "enter", "raw": "agents", "library": [String]()],
            ["op": "offerByTopic", "byTopic": ["ai": ["agents"]]],
            ["op": "toggle", "tag": "agents"],
            ["op": "select", "topic": "sports"],
         ]],
    ]

    // MARK: - FilingOrder

    static let subtopicCases: [JSON] = [
        ["name": "likely first then every other A–Z", "all": ["Running", "Strength", "Mobility", "Stretching", "Yoga", "Cardio"],
         "evidence": ["mobility", "Unknown"], "used": ["Yoga", "Mobility", "Running", "Cardio"]],
        ["name": "a habit is never preselected", "all": ["Running", "Strength", "Mobility", "Stretching", "Yoga", "Cardio"],
         "evidence": [String](), "used": ["Yoga"]],
        ["name": "the quick check's rail", "all": ["Cardio", "Mobility", "Running", "Yoga"], "evidence": ["mobility"], "used": ["Yoga"]],
        ["name": "at most three likely, evidence beats used", "all": ["A", "B", "C", "D", "E"], "evidence": ["e", "d", "c", "b"], "used": ["a"]],
        ["name": "nothing likely", "all": ["Zebra", "apple", "Mango", "banana"], "evidence": [String](), "used": [String]()],
        ["name": "spelling from all, duplicates once", "all": ["Home Workouts", "home workouts", " Yoga ", "Café", "cafe"],
         "evidence": ["HOME WORKOUTS", "yoga"], "used": ["home workouts"]],
        ["name": "numbers and case A–Z as people read it", "all": ["Item 10", "item 2", "Item 1", "zone 2", "Zone 10", "Ångström", "apple", "Apple", "_misc", "9 lives"],
         "evidence": [String](), "used": [String]()],
        ["name": "empty topic", "all": [String](), "evidence": ["x"], "used": ["y"]],
    ]

    static let tagRailCases: [JSON] = [
        ["name": "on, ✨, recent, library A–Z", "on": ["hips", "Desk"], "suggested": ["daily", "hips", "tiktok"],
         "recent": ["ankles", "daily"], "library": ["zebra", "apple", "hips", "Ankles"]],
        ["name": "the quick check's rail", "on": ["hips"], "suggested": ["desk"], "recent": ["ankles"], "library": ["zone 2", "hips", "abs"]],
        ["name": "a site name that is on stays", "on": ["TikTok", "  "], "suggested": ["instagram", "x", "prompting"],
         "recent": ["youtube shorts", "twitter"], "library": ["web", "grok", "rag", "X.com"]],
        ["name": "library sorted as people read it", "on": [String](), "suggested": [String](), "recent": [String](),
         "library": ["zone 10", "zone 2", "Zone 3", "b", "a", "é", "e", "#hash", "10k", "9k"]],
        ["name": "spaces and capitals are keyed", "on": [" Morning Run "], "suggested": ["morning run", "MORNING RUN"],
         "recent": ["Morning Run"], "library": ["morning run", "evening run"]],
        ["name": "empty", "on": [String](), "suggested": [String](), "recent": [String](), "library": [String]()],
    ]

    static let shortTagRailCases: [JSON] = [
        ["name": "the library is never listed", "on": ["hips"], "suggested": ["daily"], "recent": ["ankles"],
         "library": ["zebra", "apple"], "keep": [String](), "limit": 10],
        ["name": "the limit counts tags that are off", "on": ["a", "b", "c"], "suggested": ["d", "e"],
         "recent": ["f", "g", "h"], "library": [String](), "keep": [String](), "limit": 3],
        ["name": "one switched off stays, and nothing is added for it", "on": ["b"], "suggested": ["d"],
         "recent": ["e", "f"], "library": ["a", "z"], "keep": ["a", "b", "d", "e"], "limit": 3],
        ["name": "a full row takes no more", "on": [String](), "suggested": ["late"], "recent": ["r"],
         "library": ["k1", "k2"], "keep": ["k1", "k2"], "limit": 2],
        ["name": "empty", "on": [String](), "suggested": [String](), "recent": [String](), "library": ["a"],
         "keep": [String](), "limit": 10],
    ]

    static let tagEntryCases: [JSON] = [
        ["name": "new tag with # and capitals", "raw": "#New Tag", "on": ["zzone"], "yours": ["hips"]],
        ["name": "one of yours", "raw": " Hips ", "on": ["zzone"], "yours": ["hips"]],
        ["name": "already on", "raw": "ZZONE", "on": ["zzone"], "yours": ["hips"]],
        ["name": "only a #", "raw": "  # ", "on": ["zzone"], "yours": ["hips"]],
        ["name": "blank", "raw": "", "on": [String](), "yours": [String]()],
        ["name": "runs of space and tabs", "raw": "\t#Morning \n  Run\t", "on": [String](), "yours": ["morning run"]],
        ["name": "cut at thirty characters", "raw": "abcdefghij klmnopqrst uvwxyzabcd efgh", "on": [String](), "yours": [String]()],
        ["name": "cut lands on a space", "raw": "abcdefghij klmnopqrst uvwxyza bcdef", "on": [String](), "yours": [String]()],
        ["name": "# inside a word", "raw": "c#sharp", "on": ["csharp"], "yours": [String]()],
        ["name": "accents kept", "raw": "Café Culture", "on": [String](), "yours": ["cafe culture"]],
    ]

    static let libraryCases: [JSON] = [
        ["name": "every tag A–Z, once", "lists": [["Run", "tempo"], ["run", "hills"], ["run", "tempo", " "], ["zz"]]],
        ["name": "capped to the most used", "lists": [["Run", "tempo"], ["run", "hills"], ["run", "tempo", " "], ["zz"]], "cap": 2],
        ["name": "ties A–Z by code point when capped", "lists": [["b"], ["a"], ["C"], ["c"], ["a"]], "cap": 2],
        ["name": "a tag twice in one save counts once", "lists": [["x", "x", "X "], ["y"], ["y"]], "cap": 1],
        ["name": "cap zero", "lists": [["a"], ["b"]], "cap": 0],
        ["name": "numbers as people read them", "lists": [["zone 10"], ["zone 2"], ["Zone 3"], ["10k"], ["9k"]]],
    ]

    static let filterCases: [JSON] = [
        ["name": "prefix first", "items": ["Stretching", "Strength", "Cardio", "Home workouts", "Café culture", "Instruments"], "query": "str"],
        ["name": "accents and case", "items": ["Stretching", "Strength", "Cardio", "Home workouts", "Café culture", "Instruments"], "query": "CAFE"],
        ["name": "a leading #", "items": ["hips", "chips"], "query": "#hip"],
        ["name": "blank keeps everything", "items": ["Stretching", "Strength", "Cardio"], "query": "  "],
        ["name": "no match", "items": ["Stretching", "Strength", "Cardio"], "query": "zzsub"],
        ["name": "surrounding space", "items": ["morning run", "run club", "fun run"], "query": "  Run "],
        ["name": "accent in the query", "items": ["Cafe", "café", "Décor", "decorating"], "query": "dé"],
        ["name": "# in the middle", "items": ["csharp", "c sharp"], "query": "c#s"],
    ]

    static let railOrderCases: [JSON] = [
        ["name": "a rail keeps its order while the screen is up", "steps": [
            ["op": "order", "fresh": ["a", "b", "c"], "key": "fitness"],
            ["op": "order", "fresh": ["c", "d", "a", "b"], "key": "fitness"],
            ["op": "order", "fresh": ["x", "y"], "key": "ai"],
            ["op": "order", "fresh": ["b", "a", "d"], "key": "fitness"],
            ["op": "insertFirst", "id": "new", "key": "fitness"],
            ["op": "order", "fresh": ["b", "a", "d", "new"], "key": "fitness"],
            ["op": "arrange", "rail": ["on": ["d"], "suggested": ["a"], "recent": [String](), "library": ["b", "new"]], "key": "fitness"],
        ]],
        ["name": "typed tags lead newest first, only while present", "steps": [
            ["op": "order", "fresh": ["a", "b"], "key": "t"],
            ["op": "insertFirst", "id": "one", "key": "t"],
            ["op": "insertFirst", "id": "two", "key": "t"],
            ["op": "order", "fresh": ["a", "one", "b", "two"], "key": "t"],
            ["op": "insertFirst", "id": "one", "key": "t"],
            ["op": "order", "fresh": ["a", "b", "two", "one"], "key": "t"],
            ["op": "order", "fresh": ["b", "two"], "key": "t"],
            ["op": "order", "fresh": ["one", "a", "b", "two", "c"], "key": "t"],
        ]],
    ]

    static let recentCases: [JSON] = [
        ["name": "newest first, once each", "filings": [["sports", "Cycling", 5], ["health", "Teeth", 1], ["sports", "F1", 2], ["money", NSNull(), 30], ["art", NSNull(), 3]]],
        ["name": "limited", "filings": [["sports", "Cycling", 5], ["health", "Teeth", 1], ["sports", "F1", 2], ["money", NSNull(), 30], ["art", NSNull(), 3]], "limit": 2],
        ["name": "no filings", "filings": [[Any]]()],
        ["name": "same second goes A–Z by id", "filings": [["money", NSNull(), 4], ["ai", NSNull(), 4], ["fitness", "Yoga", 4], ["art", NSNull(), 9]]],
        ["name": "older than a year is forgotten", "filings": [["money", NSNull(), 9000], ["ai", NSNull(), 2]]],
        ["name": "eight topics, default limit", "filings": [["ai", NSNull(), 1], ["art", NSNull(), 2], ["books", NSNull(), 3], ["cars", NSNull(), 4], ["comedy", NSNull(), 5], ["diy", NSNull(), 6], ["health", NSNull(), 7], ["money", NSNull(), 8]]],
    ]

    static let wheelCases: [JSON] = [
        ["name": "a filing of yours leads with ✓, alsoGuess second", "lead": ["kind": "yours", "topicID": "art"], "alsoGuess": "ai", "recents": ["ai", "art", "money"]],
        ["name": "recents capped at six after the lead, deleted topics skipped", "lead": ["kind": "guess", "topicID": "ai"],
         "recents": ["ai", "art", "books", "cars", "comedy", "diy", "gone", "health", "money"]],
        ["name": "your own topics join the A–Z", "lead": ["kind": "unfiled"], "recents": [String](),
         "extraTopics": [["id": "custom-zz", "name": "Aardvarks"], ["id": "custom-aa", "name": "zebras"], ["id": "custom-ab", "name": "Item 10"], ["id": "custom-ac", "name": "Item 9"]]],
        ["name": "alsoGuess equal to the lead is dropped", "lead": ["kind": "guess", "topicID": "health"], "alsoGuess": "health", "recents": ["health", "money"]],
        ["name": "two topics with the same name go by id", "lead": ["kind": "unfiled"], "recents": ["money"],
         "extraTopics": [["id": "custom-b", "name": "Money"], ["id": "custom-a", "name": "Money"]]],
        ["name": "a smaller recent limit", "lead": ["kind": "guess", "topicID": "ai"], "recents": ["art", "books", "cars"], "recentLimit": 1],
    ]

    static func candidate(_ raw: JSON) -> FilingCandidate {
        FilingCandidate(categoryID: raw["categoryID"] as! String, subcategory: nil, score: 20,
                        reasons: (raw["reasons"] as! [String]).map { FilingCandidate.Reason(rawValue: $0)! },
                        altSubs: [], creator: nil, creatorPicks: 0, matched: "gpt")
    }

    static let wheelRankingCases: [JSON] = [
        ["name": "the guess leads then recents then every other topic A–Z",
         "candidates": [["categoryID": "ai", "reasons": ["keyword"]], ["categoryID": "money", "reasons": ["habit"]]], "preselect": 0,
         "filings": [["sports", "Cycling", 5], ["ai", NSNull(), 1], ["health", NSNull(), 2]]],
        ["name": "no guess leads with Not filed",
         "candidates": [["categoryID": "fitness", "reasons": ["habit"]]], "preselect": NSNull(), "filings": [[Any]]()],
        ["name": "a pin of yours leads with ✓",
         "candidates": [["categoryID": "art", "reasons": ["yours"]], ["categoryID": "money", "reasons": ["habit"]]], "preselect": 0,
         "filings": [["money", NSNull(), 3]]],
        ["name": "a guess pin with keyword is ✨",
         "candidates": [["categoryID": "art", "reasons": ["guess", "keyword"]]], "preselect": 0, "filings": [[Any]]()],
        ["name": "eight recents: two spare for the lead",
         "candidates": [["categoryID": "ai", "reasons": ["keyword"]]], "preselect": 0,
         "filings": [["ai", NSNull(), 1], ["art", NSNull(), 2], ["books", NSNull(), 3], ["cars", NSNull(), 4], ["comedy", NSNull(), 5], ["diy", NSNull(), 6], ["health", NSNull(), 7], ["money", NSNull(), 8]]],
        ["name": "a preselect out of range is unfiled",
         "candidates": [[String: Any]](), "preselect": 0, "filings": [[Any]]()],
    ]

    static let postSubtopicCases: [JSON] = [
        ["name": "about the post, not your habits",
         "input": ["url": "https://www.tiktok.com/@kaylawalks/video/1", "title": "5 minute hip mobility flow"],
         "history": [["categoryID": "fitness", "subcategory": "Yoga", "url": "https://www.tiktok.com/@kaylawalks/video/9", "hoursAgo": 1],
                     ["categoryID": "health", "subcategory": "Teeth", "hoursAgo": 0]]],
        ["name": "the AI's subtopic",
         "input": ["url": "https://www.tiktok.com/@kaylawalks/video/1", "title": "5 minute hip mobility flow"],
         "history": [JSON](), "ai": ["categoryID": "health", "subcategory": "Sleep", "confidence": "high"]],
        ["name": "nothing about the post",
         "input": ["url": "https://example.com/page", "title": "Untitled"], "history": [JSON]()],
        ["name": "a GPT post that also says cycling",
         "input": ["url": "https://www.tiktok.com/@someone/video/1", "title": "GPT prompting tips for your cycling commute"],
         "history": [JSON]()],
    ]

    static func runPostSubtopics(_ c: JSON) -> [String: [String]] {
        let raw = c["input"] as! JSON
        let input = FilingInput(url: URL(string: raw["url"] as! String)!, title: raw["title"] as? String ?? "")
        let items = (c["history"] as! [JSON]).map { h -> FilingHistoryItem in
            let creator = (h["url"] as? String).flatMap { FilingKeys.creator(author: nil, url: URL(string: $0)!) }
            return FilingHistoryItem(categoryID: h["categoryID"] as! String, subcategory: h["subcategory"] as? String,
                                     creator: creator, domain: nil,
                                     at: now.addingTimeInterval(-Double(h["hoursAgo"] as! Int) * 3600 - 60))
        }
        let memory = FilingMemory.build(from: items, now: now)
        let ai = (c["ai"] as? JSON).map { a in
            Categorizer.Suggestion(categoryID: a["categoryID"] as? String, subcategory: a["subcategory"] as? String,
                                   tags: [], score: a["confidence"] as? String == "high" ? 28 : 13)
        }
        return FilingOrder.postSubtopics(input: input, memory: memory, ai: ai, now: now)
    }

    // MARK: - Writing

    static func expect(_ cases: [JSON], _ run: (JSON) -> Any) -> [JSON] {
        cases.map { c in
            var out = c
            out["expect"] = run(c)
            caseCount += 1
            return out
        }
    }

    static func build() -> JSON {
        caseCount = 0
        let ledger = expect(ledgerCases, runLedger)
        let subtopics = expect(subtopicCases) { c in
            let rail = FilingOrder.subtopicRail(all: c["all"] as! [String], evidence: c["evidence"] as! [String], used: c["used"] as! [String])
            return ["rail": rail.map { ["name": $0.name, "likely": $0.likely, "fromPost": $0.fromPost] as JSON },
                    "preselected": orNull(FilingOrder.preselectedSubtopic(rail))] as JSON
        }
        let tagRails = expect(tagRailCases) { c in
            FilingOrder.tagRail(on: c["on"] as! [String], suggested: c["suggested"] as! [String],
                                recent: c["recent"] as! [String], library: c["library"] as! [String]).map(tagChipJSON)
        }
        let shortTagRails = expect(shortTagRailCases) { c in
            let rail = FilingOrder.tagRail(on: c["on"] as! [String], suggested: c["suggested"] as! [String],
                                           recent: c["recent"] as! [String], library: c["library"] as! [String])
            return FilingOrder.shortTagRail(rail, keep: Set(c["keep"] as! [String]), limit: c["limit"] as! Int).map(\.tag)
        }
        let tagEntries = expect(tagEntryCases) { c in
            let on = Set(c["on"] as! [String]), yours = Set(c["yours"] as! [String])
            return outcomeJSON(FilingOrder.tagEntry(raw: c["raw"] as! String, isOn: on.contains, yours: yours.contains))
        }
        let libraries = expect(libraryCases) { c in
            FilingOrder.tagLibrary(c["lists"] as! [[String]], cap: c["cap"] as? Int)
        }
        let filters = expect(filterCases) { c in
            FilingOrder.filter(c["items"] as! [String], query: c["query"] as! String)
        }
        let rails = expect(railOrderCases) { c in
            var order = RailOrder()
            return (c["steps"] as! [JSON]).map { step -> Any in
                let key = step["key"] as! String
                switch step["op"] as! String {
                case "order": return order.order(step["fresh"] as! [String], for: key)
                case "insertFirst": order.insertFirst(step["id"] as! String, for: key); return NSNull()
                default:
                    let r = step["rail"] as! JSON
                    let chips = FilingOrder.tagRail(on: r["on"] as! [String], suggested: r["suggested"] as! [String],
                                                    recent: r["recent"] as! [String], library: r["library"] as! [String])
                    return order.arrange(chips, for: key, id: \.tag).map(\.tag)
                }
            }
        }
        let recents = expect(recentCases) { c in
            let memory = memory(c["filings"] as! [[Any]])
            if let limit = c["limit"] as? Int { return QuickFileWheelList.recentTopics(memory: memory, limit: limit) }
            return QuickFileWheelList.recentTopics(memory: memory)
        }
        let wheels = expect(wheelCases) { c in
            QuickFileWheelList.make(lead: lead(c["lead"] as! JSON), alsoGuess: c["alsoGuess"] as? String,
                                    recents: c["recents"] as! [String], topics: topics(c),
                                    recentLimit: c["recentLimit"] as? Int ?? QuickFileWheelList.recentLimit).map(wheelJSON)
        }
        let wheelRankings = expect(wheelRankingCases) { c in
            let ranking = FilingRanking(candidates: (c["candidates"] as! [JSON]).map(candidate),
                                        preselect: c["preselect"] as? Int, evidence: .none)
            let memory = memory(c["filings"] as! [[Any]])
            return ["lead": leadJSON(QuickFileWheelList.lead(for: ranking)),
                    "guess": orNull(QuickFileWheelList.guess(in: ranking)?.categoryID),
                    "entries": QuickFileWheelList.make(ranking: ranking, memory: memory, topics: topics(c)).map(wheelJSON)] as JSON
        }
        let posts = expect(postSubtopicCases, runPostSubtopics)
        return [
            "about": "Filing-screen rule cases, written by Scripts/gen_filing_sections_fixture.swift from Core/QuickFile/TagLedger.swift, FilingOrder.swift and QuickFileWheelList.swift. Do not edit by hand; Scripts/test_filing_sections.mjs holds docs/tag-ledger.js and docs/filing-order.js to it.",
            "now": nowSeconds,
            "constants": ["likelyLimit": FilingOrder.likelyLimit, "recentLimit": QuickFileWheelList.recentLimit,
                          "tagLimit": FilingOrder.tagLimit,
                          "tagLength": QuickFileRefine.tagLength],
            "taxonomy": Taxonomy.all.map { ["id": $0.id, "name": $0.name] },
            "ledger": ledger,
            "subtopicRail": subtopics,
            "tagRail": tagRails,
            "shortTagRail": shortTagRails,
            "tagEntry": tagEntries,
            "tagLibrary": libraries,
            "filter": filters,
            "railOrder": rails,
            "recentTopics": recents,
            "wheelList": wheels,
            "wheelFromRanking": wheelRankings,
            "postSubtopics": posts,
        ]
    }

    static func generate() -> Data {
        func encode() -> Data {
            var data = try! JSONSerialization.data(withJSONObject: build(),
                                                   options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            data.append(0x0A)
            return data
        }
        let first = encode()
        guard encode() == first else { print("FAIL the Swift answered differently on a second run"); exit(1) }
        return first
    }
}
