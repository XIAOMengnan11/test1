import SwiftUI
import PhotosUI
import Vision
import EventKit
import UIKit

@main
struct ScheduleAssistantApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct Draft: Identifiable {
    let id = UUID()
    var title = ""
    var location = ""
    var start = Date().addingTimeInterval(3600)
    var end = Date().addingTimeInterval(7200)
    var weekly = false
    var weeks = 16
}

@MainActor
final class CalendarWriter {
    private let store = EKEventStore()
    func save(_ drafts: [Draft]) async throws {
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = try await store.requestWriteOnlyAccessToEvents()
        } else {
            granted = try await store.requestAccess(to: .event)
        }
        guard granted else { throw AppError.message("没有日历写入权限，请在设置中允许本应用访问日历。") }
        guard let calendar = store.defaultCalendarForNewEvents else { throw AppError.message("没有可写入的默认日历。请先在系统日历中添加账户。") }
        for draft in drafts {
            guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.end > draft.start else { throw AppError.message("请填写标题，并确保结束时间晚于开始时间。") }
        }
        do {
            for draft in drafts {
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                event.location = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
                event.startDate = draft.start
                event.endDate = draft.end
                if draft.weekly {
                    event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: max(1, draft.weeks)))]
                }
                try store.save(event, span: .thisEvent, commit: false)
            }
            try store.commit()
        } catch {
            store.reset()
            throw error
        }
    }
}

enum AppError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

struct ContentView: View {
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var recognized = ""
    @State private var busy = false
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var draft = Draft()
    @State private var candidates: [Draft] = []
    @State private var editing: Draft?
    private let writer = CalendarWriter()

    var body: some View {
        TabView {
            NavigationStack {
                Form {
                    Section("填写日程") { DraftFields(draft: $draft) }
                    Section {
                        Button("添加到日历") { save([draft], clearManual: true) }.disabled(busy)
                    } footer: { Text("保存到系统默认日历。每周重复按填写的次数结束。") }
                }.navigationTitle("手动添加")
            }.tabItem { Label("手动添加", systemImage: "calendar.badge.plus") }
            NavigationStack {
                Form {
                    Section {
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            Label("选择课程表或任务图片", systemImage: "photo.on.rectangle")
                        }.disabled(busy)
                        if busy { ProgressView("正在处理…") }
                    } footer: { Text("图片文字在设备上识别，不上传服务器。") }
                    Section {
                        TextEditor(text: $recognized).frame(minHeight: 180)
                        Button("从文字生成待核对日程") { candidates = ScheduleParser.parse(recognized); alertMessage = "生成了 \(candidates.count) 条日程。未匹配的文字不会导入，请对照原图检查。"; showAlert = true }
                            .disabled(recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: { Text("识别文字（可修改）") } footer: { Text("每行写一条，例如：12月12日 09:00-10:30 高数 @教学楼；或 周一 08:00-09:30 英语 @A101。课程表图片如为网格，请把每门课整理成一行，并补充日期或星期和时间。") }
                    if !candidates.isEmpty {
                        Section("待核对：\(candidates.count) 条") {
                            ForEach(candidates) { item in
                                Button { editing = item } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title).foregroundStyle(.primary)
                                        Text(item.start.formatted(date: .abbreviated, time: .shortened) + (item.weekly ? " · 每周，共\(item.weeks)次" : ""))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.onDelete { candidates.remove(atOffsets: $0) }
                            Button("全部添加到日历") { save(candidates, clearManual: false) }.disabled(busy)
                        }
                    }
                }.navigationTitle("图片导入")
                    .onChange(of: selectedPhoto) { item in if let item { recognize(item) } }
                    .sheet(item: $editing) { item in
                        EditCandidate(initial: item) { changed in
                            if let index = candidates.firstIndex(where: { $0.id == changed.id }) { candidates[index] = changed }
                        }
                    }
            }.tabItem { Label("图片导入", systemImage: "text.viewfinder") }
        }
        .alert("提示", isPresented: $showAlert) { Button("好", role: .cancel) {} } message: { Text(alertMessage) }
    }
    private func save(_ items: [Draft], clearManual: Bool) {
        busy = true
        Task {
            do {
                try await writer.save(items)
                if clearManual { draft = Draft() } else { candidates = [] }
                alertMessage = "已添加到系统默认日历。"
            } catch { alertMessage = error.localizedDescription }
            busy = false; showAlert = true
        }
    }
    private func recognize(_ item: PhotosPickerItem) {
        busy = true
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self), let uiImage = UIImage(data: data), let cgImage = uiImage.cgImage else { throw AppError.message("无法读取图片，请重新选择。") }
                let orientation = CGImagePropertyOrientation(uiImage.imageOrientation)
                let lines = try await Task.detached(priority: .userInitiated) { () throws -> String in
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["zh-Hans", "en-US"]
                    request.usesLanguageCorrection = true
                    try VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([request])
                    return (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                }.value
                recognized = lines
                candidates = []
                if lines.isEmpty { alertMessage = "没有识别到文字，请尝试清晰图片。"; showAlert = true }
            } catch { alertMessage = error.localizedDescription; showAlert = true }
            selectedPhoto = nil; busy = false
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

struct DraftFields: View {
    @Binding var draft: Draft
    var body: some View {
        TextField("事情或课程名称", text: $draft.title)
        TextField("地点（可选）", text: $draft.location)
        DatePicker("开始", selection: $draft.start)
        DatePicker("结束", selection: $draft.end)
        Toggle("每周重复", isOn: $draft.weekly)
        if draft.weekly { Stepper("共 \(draft.weeks) 次", value: $draft.weeks, in: 1...52) }
    }
}
struct EditCandidate: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    var onSave: (Draft) -> Void
    init(initial: Draft, onSave: @escaping (Draft) -> Void) { _draft = State(initialValue: initial); self.onSave = onSave }
    var body: some View {
        NavigationStack {
            Form { DraftFields(draft: $draft) }
                .navigationTitle("核对日程")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { onSave(draft); dismiss() } }
                }
        }
    }
}

enum ScheduleParser {
    static func parse(_ input: String, now: Date = Date()) -> [Draft] {
        input.components(separatedBy: .newlines).compactMap { parseLine($0, now: now) }
    }
    static func parseLine(_ original: String, now: Date) -> Draft? {
        let line = original.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: "～", with: "-").replacingOccurrences(of: "—", with: "-").replacingOccurrences(of: "至", with: "-")
        let datePattern = #"(?:(\d{4})[年/.-])?(\d{1,2})[月/.-](\d{1,2})日?|(?:周|星期)([一二三四五六日天])"#
        let timePattern = #"(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})"#
        guard let dm = match(datePattern, line), let tm = match(timePattern, line) else { return nil }
        func group(_ m: NSTextCheckingResult, _ n: Int) -> String? {
            guard n < m.numberOfRanges, let r = Range(m.range(at: n), in: line) else { return nil }
            return String(line[r])
        }
        guard let h1 = Int(group(tm, 1) ?? ""), let m1 = Int(group(tm, 2) ?? ""), let h2 = Int(group(tm, 3) ?? ""), let m2 = Int(group(tm, 4) ?? ""), h1 < 24, h2 < 24, m1 < 60, m2 < 60 else { return nil }
        let cal = Calendar.current
        var day: Date
        let weekday = group(dm, 4)
        if let weekday {
            let indexes = ["日": 1, "天": 1, "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7]
            guard let desired = indexes[weekday], let result = cal.date(byAdding: .day, value: (desired - cal.component(.weekday, from: now) + 7) % 7, to: cal.startOfDay(for: now)) else { return nil }
            day = result
        } else {
            guard let month = Int(group(dm, 2) ?? ""), let d = Int(group(dm, 3) ?? "") else { return nil }
            let year = Int(group(dm, 1) ?? "") ?? cal.component(.year, from: now)
            guard let result = cal.date(from: DateComponents(year: year, month: month, day: d)), cal.component(.month, from: result) == month, cal.component(.day, from: result) == d else { return nil }
            day = result
        }
        guard let start = cal.date(bySettingHour: h1, minute: m1, second: 0, of: day), let end = cal.date(bySettingHour: h2, minute: m2, second: 0, of: day), end > start else { return nil }
        var rest = line
        for range in [dm.range, tm.range].sorted(by: { $0.location > $1.location }) {
            if let r = Range(range, in: rest) { rest.removeSubrange(r) }
        }
        let parts = rest.components(separatedBy: CharacterSet(charactersIn: "@＠"))
        let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) ?? ""
        guard !title.isEmpty else { return nil }
        var draft = Draft(); draft.title = title; draft.location = parts.dropFirst().joined(separator: "@").trimmingCharacters(in: .whitespacesAndNewlines); draft.start = start; draft.end = end; draft.weekly = weekday != nil
        return draft
    }
    static func match(_ pattern: String, _ text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }
}

