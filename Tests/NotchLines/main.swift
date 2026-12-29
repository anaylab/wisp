import Foundation

var passed = 0, failed = 0
func check(_ name: String, _ condition: Bool) {
    if condition { passed += 1; print("  ✓ \(name)") } else { failed += 1; print("  ✗ \(name)") }
}

func line(_ kind: NotchLine.Kind, _ id: String? = nil) -> NotchLine {
    NotchLine(id: id ?? "\(kind)", kind: kind, title: "\(kind)")
}
func ids(_ layout: NotchLinePolicy.Layout) -> [String] { layout.lines.map(\.id) }

print("Which line shows")
let everything = NotchLine.Kind.allCases.reversed().map { line($0) }
let folded = NotchLinePolicy.layout(of: everything, hasAnswer: false, showsAll: false)
check("only one line shows, the rest are counted", folded.lines.count == 1 && folded.hiddenCount == everything.count - 1)
check("a running browser task comes first, so Stop is there", folded.lines.first?.kind == .liveTask)
let withoutTask = everything.filter { $0.kind != .liveTask }
check("then what waits for an OK", NotchLinePolicy.layout(of: withoutTask, hasAnswer: false, showsAll: false).lines.first?.kind == .approval)
let quiet = [line(.canvasChange), line(.finishedWork), line(.meeting)]
check("a meeting about to start beats finished work", ids(NotchLinePolicy.layout(of: quiet, hasAnswer: false, showsAll: false)) == ["meeting"])
check("nothing going on means no line and no more", NotchLinePolicy.layout(of: [], hasAnswer: false, showsAll: false) == .init(lines: [], hiddenCount: 0))
check("one line has nothing behind it", NotchLinePolicy.layout(of: [line(.meeting)], hasAnswer: false, showsAll: false).hiddenCount == 0)

print("Show all")
let all = NotchLinePolicy.layout(of: everything, hasAnswer: false, showsAll: true)
check("every line shows, in order", all.lines.map(\.kind) == NotchLine.Kind.allCases && all.hiddenCount == 0)
let approvals = [line(.runningWork, "r1"), line(.approval, "a1"), line(.runningWork, "r2"), line(.approval, "a2")]
check("lines of one kind keep their order", ids(NotchLinePolicy.layout(of: approvals, hasAnswer: false, showsAll: true)) == ["a1", "a2", "r1", "r2"])

print("Under an answer")
check("the other lines step aside", NotchLinePolicy.layout(of: withoutTask, hasAnswer: true, showsAll: true) == .init(lines: [], hiddenCount: 0))
check("a running task keeps its Stop", ids(NotchLinePolicy.layout(of: everything, hasAnswer: true, showsAll: false)) == ["liveTask"])

print("Titles")
check("a job is called by its name", NotchLinePolicy.plainTitle("Job · Weekly review") == "Weekly review")
check("so is a buddy", NotchLinePolicy.plainTitle("Buddy · Briefer") == "Briefer")
check("the user's own words are left alone", NotchLinePolicy.plainTitle("Job hunting tips") == "Job hunting tips")

print("\n\(passed)/\(passed + failed) passed")
exit(failed == 0 ? 0 : 1)
