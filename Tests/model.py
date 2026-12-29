"""Run from the repository root. Exercise Swift model methods with fake assets and PhotoKit outcomes."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
s=Path('LibraryModel.swift').read_text()
i=Path('Insights.swift').read_text()
def part(a,b):return s[s.index(a):s.index(b,s.index(a))]
t='import Foundation\n'+i[i.index('struct Session'):i.index('// Stream')]+part('// Decisions','@MainActor')+i[i.index('struct ScanResult'):i.index('enum LocalScan')]+i[i.index('func textCategories'):]
t+='''
class PHAsset {
 let localIdentifier: String
 var burstIdentifier: String?
 init(_ id:String){localIdentifier=id}
}
class TestModel {
 var history=[Decision]()
 var deck=(0..<50000).map { PHAsset(String($0)) }
 var reviewed=[String:Choice]()
 var cursor=0
 var deleting=false
 var pendingIDs=[String]()
 var pending=Set<String>()
 var pendingBytes:Int64=0
 var reviewedInDeck=0
 var sizes:[String:Int64]=["49999":25000000]
 var sessions=[Session()]
 var filter=MediaFilter.all
 var results=[MediaFilter:ScanResult]()
 func persist(){}
 func sizePendingItems(){}
'''
t+=part('    var current:', '    var pendingAssets:')+part('    var keptCount:', '    func readSize')+part('    func browse','    func cancelScan')+part('    func resumeReview','    func deleteQueued')
t+='func complete(_ success: Bool,_ deletingIDs:Set<String>) { if success {\n'+part('                    self.history.removeAll { deletingIDs','                    self.lastDeletionCount')+'}}}\n'
t+='''
let legacy = #"{"history":[{"id":"old","choice":"delete"}],"filter":"Live Photos","order":"Shuffle","year":2026,"month":3}"#
private let state = try JSONDecoder().decode(SavedState.self,from:Data(legacy.utf8))
assert(state.sessions == nil && state.history.first?.id == "old" && state.order == .shuffle && state.month==3)
let m=TestModel()
m.browse(49999)
assert(m.history.isEmpty)
m.decide(.delete,assetID:"49999")
assert(m.cursor==0 && m.pendingBytes==25000000)
m.undo()
assert(m.pendingBytes==0 && m.pendingIDs.isEmpty && m.cursor==49999)
m.decide(.delete,assetID:"49999")
m.keepSelected(["0","1","49999"])
assert(m.cursor==2 && m.keptCount==2 && m.reviewedInDeck==3)
m.complete(false,["49999"])
assert(m.pendingBytes==25000000 && m.lifetime.count==0)
m.complete(true,["49999"])
assert(m.pendingBytes==0 && m.lifetime.count==1 && m.lifetime.bytes==25000000)
m.newSession()
assert(m.sessions.last!.count==0 && m.lifetime.count==1)
m.sessions[1].record([nil,1000000000])
let decoded = try JSONDecoder().decode([Session].self,from:JSONEncoder().encode(m.sessions))
assert(decoded.count==2 && m.lifetime.unknown==1 && m.lifetime.bytes==1025000000)
print("50k deck, legacy migration, browse, compare, wrap, undo, deletion outcomes, session and lifetime checks passed")
'''
t += """
assert(textCategories(["total 10.00"], labels: []).contains(.receipts))
assert(textCategories(["meeting notes"], labels: ["whiteboard"]).contains(.boards))
assert(textCategories(["todo"], labels: []).contains(.notes))
assert(textCategories(["report"], labels: ["document"]).contains(.documents))
"""
with TemporaryDirectory() as work:
    source = Path(work, 'model.swift')
    source.write_text(t)
    subprocess.run(['swift', '-module-cache-path', work, str(source)], check=True)

# Exercise the production scan lifecycle with a controlled asynchronous worker.
scan = 'import Foundation\n' + part('enum MediaFilter', 'enum ReviewOrder')
scan += i[i.index('struct ScanResult'):i.index('enum LocalScan')]
scan += '''
enum LocalScan {
    static func run(_ assets: [Int], filter: MediaFilter,
                    progress: @escaping @MainActor (Int, ScanResult) -> Void) async -> ScanResult {
        var result = ScanResult()
        result.pair("a", "b")
        result.textMatches[.notes] = ["a"]
        result.textMatches[.receipts] = ["b"]
        await progress(1, result)
        try? await Task.sleep(nanoseconds: 50_000_000)
        result.pair("b", "c")
        return result
    }
}

@MainActor final class ScanModel {
    var allAssets = [1, 2]
    var filter = MediaFilter.all
    var scanTask: Task<Void, Never>?
    var loaded = true, loading = false, hasAccess = true, scanCancelled = false
    var scanProgress: Double?
    var scanNote = ""
    var results = [MediaFilter: ScanResult]()
    var completed = Set<MediaFilter>()
    var sizes = [String: Int64]()
    var restoring = false
    func persist() {}
    func rebuild(preserveShuffle: Bool, preserveSelection: Bool = false) {}
    func select(_ next: MediaFilter) {
        let old = filter
        filter = next
        settingsChanged(previous: old)
    }
'''
scan += part('    func cancelScan()', '    var total:') + part('    private func settingsChanged', '    func reshuffle')
scan += '''
}
@main struct Checks {
    @MainActor static func main() async {
        let model = ScanModel()
        model.select(.similar)
        assert(model.scanProgress == 0)
        while model.scanProgress == 0 { await Task.yield() }
        assert(model.results[.similar]?.matches.count == 2)
        model.cancelScan()
        assert(model.scanCancelled && model.completed.isEmpty)
        model.select(.notes)
        model.select(.receipts)
        await model.scanTask?.value
        assert(model.results[.notes]?.matches == ["a"])
        assert(model.results[.receipts]?.matches == ["b"])
        model.select(.notes)
        assert(model.scanTask == nil)
        model.select(.similar)
        await model.scanTask?.value
        assert(model.results[.similar]?.matches.count == 3)
        assert(model.scanProgress == nil)
        print("Auto-start, partial matches, cancellation, shared OCR, caching and completion passed")
    }
}
'''
with TemporaryDirectory() as work:
    source = Path(work, 'scan.swift')
    source.write_text(scan)
    binary = Path(work, 'scan')
    subprocess.run(['swiftc', '-parse-as-library', '-module-cache-path', work, str(source), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=10)
