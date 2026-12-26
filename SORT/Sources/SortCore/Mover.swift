import Darwin
import Foundation

/// The only code in SORT that moves or renames anything. It works within one disk, and
/// macOS itself refuses the rename if the name is taken. The Bin is the one of
/// macOS; nothing here deletes a file or empties the Bin.
public final class Mover: @unchecked Sendable {
    let home: Home, store: Store
    private let wait: () -> Void
    private let bin: (URL) throws -> URL

    public init(home: Home, store: Store, beforeEachMove: @escaping () -> Void = {},
                bin: @escaping (URL) throws -> URL = Mover.systemBin) throws {
        self.home = home; self.store = store; wait = beforeEachMove; self.bin = bin
        try recover()
    }

    public static func systemBin(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw CocoaError(.fileNoSuchFile) }
        return result as URL
    }

    /// Looks at the disk to settle what an interruption left open.
    public func recover() throws {
        for batch in try store.batches() {
            for var move in batch.moves where move.state == .planned || move.state == .returning {
                let going = move.state == .planned
                // Its place in the Bin was not written down yet, but the file can still be found by its number.
                if going, move.isBinned, Stamp(home.url(move.from).path)?.isSameFile(as: move.stamp) != true, let there = Self.find(move.stamp) {
                    move.to = there
                }
                let arrived = Stamp(home.url(going ? move.to : move.from).path).map { $0.isSameFile(as: move.stamp) } ?? false
                move.state = going ? (arrived ? .moved : .skipped) : (arrived ? .returned : .moved)
                move.problem = arrived ? nil : "SORT was interrupted"
                try store.set(move)
            }
        }
    }

    /// Moves what the user approved, and nothing else.
    public func organise(_ approved: [Proposal], protected: [String], at now: Date = Date()) throws -> Batch {
        // The Bin first: the copy that stays is then still where it was compared.
        let going = approved.filter(\.isBinning) + approved.filter { $0.isGoing && !$0.isBinning }
        let discarded = Set(going.filter(\.isBinning).map(\.id))
        var batch = try store.plan(going.map {
            ($0.item.path, $0.isBinning ? Self.unknown : $0.target, $0.item.stamp, $0.isMoving && !$0.isChosen ? $0.rule : nil, $0.isBinning)
        }, at: now)
        let protection = Protection(home: home, named: protected), writing = Writing()
        for i in batch.moves.indices {
            wait()
            let problem = whyNot(batch.moves[i], going[i], protection, writing) ?? whyKeep(going[i], discarded) ?? (batch.moves[i].isBinned ? discard(&batch.moves[i]) : nil)
                ?? (batch.moves[i].isBinned ? nil : rename(batch.moves[i].from, batch.moves[i].to, makingFolder: batch.moves[i].isMoving))
            batch.moves[i].state = problem == nil ? .moved : .skipped
            batch.moves[i].problem = problem
            try store.set(batch.moves[i])
        }
        return batch
    }

    /// A copy may only go while another one is still there, unless the user sends them all.
    private func whyKeep(_ approved: Proposal, _ discarded: Set<String>) -> String? {
        let staying = approved.twins.filter { !discarded.contains($0.path) }
        guard approved.isBinning, !staying.isEmpty else { return nil }
        return staying.contains { Stamp(home.url($0.path).path)?.isUnchanged(since: $0.stamp) == true } ? nil : "The copy that should stay has changed"
    }

    private static let unknown = "/.Trash"

    /// Into the Bin of macOS, which gives the file another name there if it has to.
    private func discard(_ move: inout Move) -> String? {
        do {
            move.to = try bin(home.url(move.from)).path
            return nil
        } catch { return "macOS did not move it to the Bin: \(error.localizedDescription)" }
    }

    /// Where a file is now, if it is in a Bin and unchanged.
    private static func find(_ stamp: Stamp) -> String? {
        let fd = open("/.vol/\(stamp.device)/\(stamp.inode)", O_EVTONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &path) == 0 else { return nil }
        let there = String(cString: path)
        return there.contains("/.Trash/") && Stamp(there)?.isUnchanged(since: stamp) == true ? there : nil
    }

    private func whyNot(_ move: Move, _ approved: Proposal, _ protection: Protection, _ writing: Writing) -> String? {
        let path = home.url(move.from).path
        guard let now = Stamp(path) else { return "No longer there" }
        guard now.isUnchanged(since: move.stamp) else { return "Changed since the scan" }
        if let why = protection.whyKept(approved.item) { return why }
        if approved.isRenaming, let why = Naming.problem(approved.stem!, ending: approved.ending) { return why }
        // A new name in the same folder needs no destination.
        if move.isMoving, let why = protection.whyClosed((move.to as NSString).deletingLastPathComponent) { return why }
        return writing.to(path, now) ? "Being written by another application" : nil
    }

    /// Puts back everything from this batch that is still where SORT left it.
    public func undo(_ id: Int64) throws -> Batch {
        guard var batch = try store.batch(id) else { throw Store.Failure(message: "This organisation is not in the history.") }
        let writing = Writing()
        for i in batch.moves.indices.reversed() where batch.moves[i].state == .moved {
            wait()
            let move = batch.moves[i], path = home.url(move.to).path
            let problem: String?
            if let now = Stamp(path) {
                if !now.isUnchanged(since: move.stamp) { problem = move.isBinned ? "Changed since it was moved to the Bin" : "Changed since it was moved" }
                else if writing.to(path, now) { problem = "Being written by another application" }
                else {
                    batch.moves[i].state = .returning
                    try store.set(batch.moves[i])
                    problem = rename(move.to, move.from, makingFolder: false)
                }
            } else { problem = move.isBinned ? "No longer in the Bin" : "No longer where SORT put it" }
            batch.moves[i].state = problem == nil ? .returned : .moved
            batch.moves[i].problem = problem
            try store.set(batch.moves[i])
        }
        return batch
    }

    private func rename(_ from: String, _ to: String, makingFolder: Bool) -> String? {
        let source = home.url(from).path, target = home.url(to).path
        let folder = (target as NSString).deletingLastPathComponent
        if makingFolder {
            do { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) } catch {
                return "The folder could not be created: \(error.localizedDescription)"
            }
        }
        guard let there = Stamp(folder), there.isFolder else { return "\(Home.spoken((to as NSString).deletingLastPathComponent)) no longer exists" }
        guard renamex_np(source, target, UInt32(RENAME_EXCL)) != 0 else { return nil }
        switch errno {
        case EEXIST, ENOTEMPTY: return "That name is already taken there"
        case EXDEV: return "On another disk"
        case ENOENT: return "No longer there"
        case EPERM, EACCES: return "macOS did not allow it"
        case let e: return String(cString: strerror(e))
        }
    }
}

/// Files that a running application has open for writing.
final class Writing {
    private var taken = Date.distantPast
    private var files: Set<[Int64]> = []
    private var paths: [String] = []

    func to(_ path: String, _ stamp: Stamp) -> Bool {
        if Date().timeIntervalSince(taken) > 1 { look() }
        return stamp.isFolder ? paths.contains { $0.hasPrefix(path + "/") } : files.contains([stamp.device, stamp.inode])
    }

    private func look() {
        files = []; paths = []
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return taken = Date() }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        for pid in pids.prefix(Int(max(0, found))) where pid != getpid() {
            let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard size > 0 else { continue }
            var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, size)
            for fd in list.prefix(Int(max(0, got)) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let n = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, n) == n,
                      info.pfi.fi_openflags & UInt32(FWRITE) != 0 else { continue }
                let s = info.pvip.vip_vi.vi_stat
                files.insert([Int64(Int32(bitPattern: s.vst_dev)), Int64(bitPattern: s.vst_ino)])
                paths.append(withUnsafeBytes(of: info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) })
            }
        }
        taken = Date()
    }
}
