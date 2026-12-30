import Foundation

extension Workspace {
    func authorizeWrite() throws {
        guard signedIn else { throw Problem("请先登录。", 401) }
        guard !blocked else { throw Problem("正在同步其他修改，请稍后再试。") }
    }
    func verifySession(_ stamp: UUID) throws {
        if sessionID != stamp || !signedIn { throw CancellationError() }
    }
    private func storeRecord(_ value: V) throws {
        guard !value.id.s.isEmpty, value.version.present else { throw Problem("未收到有效的申请记录，请刷新后核对。") }
        var list = rows.list
        if let i = list.firstIndex(where: { $0.id == value.id }) { list[i] = value } else { list.append(value) }
        rows = .array(list)
        changedID = value.id.s
        recompute()
        lastSync = Date()
    }
    func syncSaved(_ stamp: UUID) async {
        do {
            let value = try await api.get("applications")
            try verifySession(stamp)
            saved = value
            partial["applications"] = nil
        } catch { if stamp == sessionID { partial["applications"] = error.localizedDescription } }
    }
    @discardableResult func edit(_ record: V, fields: V, key: String? = nil) async throws -> V {
        try authorizeWrite()
        let stamp = sessionID
        saving = true
        defer { saving = false }
        let new = record.id.s.isEmpty
        let reply: V
        do {
            if new {
                reply = try await api.send("application-records", "POST", fields, key: key ?? UUID().uuidString)
            } else {
                guard item(record.id.s).version == record.version else { throw Problem("申请已更新，请重新打开。", 409) }
                reply = try await api.send(
                    "application-records/" + record.id.s, "PATCH", fields.with(["baseVersion": record.version]))
            }
            try verifySession(stamp)
            guard new || reply.id == record.id else { throw Problem("返回的申请编号不匹配，请刷新。") }
            try storeRecord(reply)
            if reply.programId.present { await syncSaved(stamp) }
            return reply
        } catch let issue as Problem where issue.status == 409 {
            await loadPrivate()
            throw issue
        }
    }
    func remove(_ record: V) async throws {
        try authorizeWrite()
        let stamp = sessionID
        saving = true
        defer { saving = false }
        do {
            _ = try await api.send(
                "application-records/" + record.id.s, "DELETE", query: ["baseVersion": record.version.s])
            try verifySession(stamp)
            rows = .array(rows.list.filter { $0.id != record.id })
            recompute()
            if record.programId.present { await syncSaved(stamp) }
            toast("已从我的申请移除")
        } catch {
            await loadPrivate()
            throw error
        }
    }
    func patchStatus(_ row: V, to status: String, mayRetry: Bool = true) async {
        let stamp = sessionID
        do {
            try await edit(row, fields: ["status": V(status)])
            toast(row.school.s + " · " + self.status(status))
        } catch let error as Problem where error.status == 409 {
            guard sessionID == stamp else { return }
            let current = item(row.id.s)
            guard current.present, current.version != row.version, partial["application-records"] == nil else {
                report(error)
                return
            }
            switch rules("resolveStaleField", row.status, V(status), current.status).s {
            case "adopt": toast("申请状态已同步")
            case "retry" where mayRetry: await patchStatus(current, to: status, mayRetry: false)
            default: modal = .statusChange(row.id.s, status)
            }
        } catch { report(error) }
    }
    func requestProgram(_ program: V) async {
        guard signedIn else {
            pendingProgram = program
            modal = .login
            return
        }
        let token = sessionID
        do { try await addProgram(program) } catch {
            guard token == sessionID, !(error is CancellationError) else { return }
            if (error as? Problem)?.status == 401 {
                report(error)
                return
            }
            addition = CatalogNotice(program: program, failure: error.localizedDescription)
        }
    }
    func openRecord(_ record: V) {
        addition = nil
        picked = record.id.s
        modal = nil
        navigate(.applications)
    }
    func undoAddition(_ notice: CatalogNotice) async throws {
        guard notice.created, notice.confirmed, notice.id == addition?.id else { return }
        addition = nil
        let original = notice.record
        guard !original.version.s.isEmpty, item(original.id.s).version == original.version else {
            throw Problem("这条申请已在别处修改，请核对后再移除。", 409)
        }
        try await remove(original)
    }
    func addProgram(_ item: V) async throws {
        try authorizeWrite()
        guard !item.slug.s.isEmpty else { throw Problem("未识别到项目。") }
        let stamp = sessionID
        if let found = rows.list.first(where: { $0.programId == item.slug }) {
            openRecord(found)
            return
        }
        let band = try rules.apply("bandFor", [profile, item])
        let provisional = try rules.apply("provisionalRecord", [item, V(today)])
        let notice = CatalogNotice(program: item, record: provisional, created: true, confirmed: false)
        let start = ContinuousClock.now
        saving = true
        addingSlug = item.slug.s
        defer {
            saving = false
            if stamp == sessionID {
                Task { [weak self] in
                    try? await Task.sleep(until: start.advanced(by: .milliseconds(600)), clock: .continuous)
                    if self?.addingSlug == item.slug.s && self?.sessionID == stamp { self?.addingSlug = "" }
                }
            }
        }
        addition = notice
        rows = .array(rows.list + [provisional])
        recompute()
        do {
            let (reply, status) = try await api.response(
                "application-records/catalog", "POST",
                ["programId": item.slug, "tier": band.tier, "needsReview": band.needsReview])
            try verifySession(stamp)
            guard reply.programId == item.slug, !reply.version.s.isEmpty else { throw Problem("请刷新并核对申请项目。") }
            rows = .array(rows.list.filter { $0.id != provisional.id })
            try storeRecord(reply)
            if addition?.id == notice.id {
                addition = CatalogNotice(program: item, record: reply, created: status == 201)
            }
            await syncSaved(stamp)
        } catch {
            try verifySession(stamp)
            addingSlug = ""
            rows = .array(rows.list.filter { $0.id != provisional.id || !$0.version.s.isEmpty })
            recompute()
            // A lost response may still represent a successful write. Never offer undo without a 201.
            await loadPrivate()
            try verifySession(stamp)
            if let found = rows.list.first(where: { $0.programId == item.slug }) {
                if addition?.id == notice.id { addition = CatalogNotice(program: item, record: found) }
            } else {
                addition = nil
                throw error
            }
        }
    }
    func toggleChecks(_ record: V, items: [V], ready: Bool) async {
        guard signedIn else {
            modal = .login
            return
        }
        let marks = items.filter { !$0.key.s.isEmpty && $0.digest.present }
        guard !marks.isEmpty else { return }
        let tick = Dictionary(marks.map { ($0.key.s, V(ready)) }, uniquingKeysWith: { _, b in b })
        guard let changes = try? rules.apply("tickChanges", [record.materials, .object(tick)]), changes.present
        else { return }
        do { try await edit(record, fields: changes) } catch { report(error) }
    }
    func saveProfile(_ change: V, version: V) async throws {
        try authorizeWrite()
        guard version.present, version == profile.version else { throw Problem("申请背景已变化，请核对。", 409) }
        saving = true
        defer { saving = false }
        let stamp = sessionID
        do {
            let p = try await api.send("profile", "PATCH", change.with(["baseVersion": version]))
            try verifySession(stamp)
            guard p.version.present else { throw Problem("没有收到更新后的背景，请刷新。") }
            profile = config.empty.with(p.obj)
            recompute()
            lastSync = Date()
        } catch let error as Problem where error.status == 409 {
            await loadPrivate()
            throw error
        }
    }
    func prepareTasks() async {
        guard signedIn, !blocked, schedule.sync.present,
            partial["roadmap"] == nil, partial["profile"] == nil, partial["application-records"] == nil
        else { return }
        saving = true
        defer { saving = false }
        let stamp = sessionID
        let payload = schedule.sync
        do {
            let response = try await api.send("roadmap/tasks", "PUT", payload)
            try verifySession(stamp)
            guard response.created.n + response.updated.n == payload.rows.list.count else {
                throw Problem("路线图部分变更未保存，请刷新。")
            }
            // PUT acknowledges counts only. GET returns the server-assigned ids and versions.
            let stored = try await api.get("roadmap")
            try verifySession(stamp)
            guard stored.tasks.isList,
                Set(payload.rows.list.map(\.materialKey)).isSubset(
                    of: Set(stored.tasks.list.map(\.materialKey)))
            else {
                throw Problem("路线图已提交，尚未读回所有步骤。请刷新后重试。")
            }
            tasks = stored
            recompute()
            guard !schedule.sync.present else { throw Problem("当前路线图与读回版本不一致，请刷新后核对。") }
            partial["taskSync"] = nil
        } catch { if sessionID == stamp { partial["taskSync"] = error.localizedDescription } }
    }
    func toggleJob(_ job: V) async {
        guard signedIn else {
            modal = .login
            return
        }
        if !job.row.present { await prepareTasks() }
        guard
            let current = schedule.drawing.stretches.list.flatMap({ $0.jobs.list }).first(where: {
                $0.materialId == job.materialId
            }),
            current.row.version.present, current.done == job.done, !current.row.id.s.isEmpty
        else {
            toast("步骤已变更，请刷新后核对。")
            return
        }
        guard !blocked else { return }
        saving = true
        defer { saving = false }
        let stamp = sessionID
        let value: V = job.done.flag ? "pending" : "completed"
        do {
            let updated = try await api.send(
                "roadmap/tasks/" + current.row.id.s, "PATCH",
                ["status": value, "baseVersion": current.row.version])
            try verifySession(stamp)
            guard updated.id == current.row.id, updated.status == value else { throw Problem("没有收到更新后的状态。") }
            tasks.tasks = .array(tasks.tasks.list.map { $0.id == updated.id ? updated : $0 })
            recompute()
        } catch {
            await loadPrivate()
            report(error)
        }
    }
}
