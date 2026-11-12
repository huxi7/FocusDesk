/**
 * [INPUT]: 依赖 Domain 的快照、片段、统计日与计划值类型。
 * [OUTPUT]: 生成 120 个统计日的学习与开发模拟历史；所有片段截至注入时刻。
 * [POS]: 仅供 seed-dev 工具调用。按日节奏和学习阶段造样本，不连接存储或系统服务。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum DevelopmentSample {
    static let dayCount = 120

    static func make(now: Date, timeZone: TimeZone, dayStartHour: Int = 4) -> WorkspaceSnapshot {
        let boundary = DayBoundary(timeZone: timeZone, startHour: dayStartHour)
        let today = boundary.day(containing: now)
        let created = boundary.start(of: today.adding(days: 1 - dayCount))
        let categories = ["数学", "英语", "开发", "阅读", "复盘"].map {
            CategoryRecord(name: $0, createdAt: created, updatedAt: created)
        }
        var snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: timeZone.identifier,
                                         dayStartHour: dayStartHour, categories: categories)
        var random = SampleRandom()
        for offset in (0..<dayCount).reversed() {
            let day = today.adding(days: -offset)
            let progression = dayCount - 1 - offset
            let plan = dayPlan(offset: offset, day: day, random: &random)
            guard !plan.isEmpty else { continue }
            var records: [SessionRecord] = []
            var availableFrom = boundary.start(of: day)
            for block in plan {
                let wallDay = block.minute >= 1440 ? day.adding(days: 1) : day
                let minute = block.minute % 1440
                let scheduled = boundary.instant(hour: minute / 60, minute: minute % 60, on: wallDay)
                    .addingTimeInterval(Double(random.int(0...59)))
                let start = max(scheduled, availableFrom)
                let limit = min(now.addingTimeInterval(-90 * 60), boundary.interval(of: day).end.addingTimeInterval(-60))
                guard start.addingTimeInterval(8 * 60) < limit else { continue }
                let task = task(for: block.kind, progression: progression, random: &random)
                let duration = Double(random.int(block.duration) * 60 + random.int(0...59))
                let chunks = duration > 85 * 60 ? random.int(2...3) : (duration > 42 * 60 && random.chance(44) ? 2 : 1)
                var cursor = start
                var ranges: [(Date, Date)] = []
                var remaining = duration
                var pauses: [Int] = []
                for chunk in 0..<chunks {
                    let seconds = chunk == chunks - 1 ? remaining
                        : remaining / Double(chunks - chunk) * Double(random.int(78...115)) / 100
                    let end = min(cursor.addingTimeInterval(seconds), limit)
                    guard end.timeIntervalSince(cursor) >= 3 * 60 else { break }
                    ranges.append((cursor, end))
                    remaining -= end.timeIntervalSince(cursor)
                    if chunk < chunks - 1 {
                        let pause = random.chance(15) ? random.int(24...49) : random.int(3...13)
                        pauses.append(pause)
                        cursor = end.addingTimeInterval(Double(pause * 60 + random.int(0...59)))
                    }
                }
                guard let last = ranges.last else { continue }
                let manual = random.chance(5)
                let edited = !manual && random.chance(4)
                var note = "[模拟数据] " + task.note
                if ranges.count > 1, let longest = pauses.max() {
                    note += longest >= 24 ? " 中间去吃饭，回来后接着做。" : " 中间起身休息了一会儿，接着完成剩下的部分。"
                }
                if last.1 == limit { note += " 这次先到这里，剩下的下次继续。" }
                if manual { note += " 刚开始忘记点计时，按手边的草稿时间补记。" }
                if edited { note += " 收尾时才想起停止计时，已把结束时间修到实际收工时刻。" }
                let category = block.kind == .misc ? nil : categories[block.kind.categoryIndex].id
                var record = SessionRecord(title: task.title, categoryID: category, note: note, status: .ended,
                    createdAt: manual ? min(last.1.addingTimeInterval(25 * 60), now) : start,
                    endedAt: last.1, updatedAt: min(last.1.addingTimeInterval(manual ? 25 * 60 : (edited ? 8 * 60 : 0)), now),
                    source: manual ? .manual : .timer, isEdited: edited)
                record.segments = ranges.map {
                    SegmentRecord(sessionID: record.id, startedAt: $0.0, endedAt: $0.1,
                                  source: manual ? .manual : .timer, isEdited: edited)
                }
                records.append(record)
                availableFrom = last.1.addingTimeInterval(Double(random.int(7...28) * 60))
            }
            guard let first = records.first?.segments.first?.startedAt else { continue }
            // 到达与开工分别取值。少数日子开机后拖了很久才开始。
            let delay = random.chance(17) ? random.int(48...112) : random.int(6...31)
            let arrival = max(boundary.start(of: day), first.addingTimeInterval(-Double(delay * 60)))
            snapshot.arrivals.append(ArrivalRecord(day: day, arrivedAt: arrival))
            snapshot.sessions.append(contentsOf: records)
        }
        addRecentSession(to: &snapshot, now: now, boundary: boundary, random: &random)
        snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, floorSeconds: 2 * 3600, endOfDayMinutes: 23 * 60 + 30)
        snapshot.nextFirstTask = NextFirstTask(day: today.adding(days: 1), title: "高数错题复盘 · 微分近似与误差")
        snapshot.countdowns = [
            countdown("高数阶段测验", today: today, start: -25, target: 12),
            countdown("英语四级 · 第二轮真题", today: today, start: -62, target: 32),
            countdown("FocusDesk · 一周试用复盘", today: today, start: -7, target: 7, pinned: false),
            countdown("《深度工作》读完并整理笔记", today: today, start: -18, target: 18, pinned: false),
            countdown("高数第一轮错题整理", today: today, start: -45, target: -3, pinned: false),
            countdown("暑期基础复习", today: today, start: -118, target: -74, pinned: false, archived: true),
            countdown("英语词汇第一轮", today: today, start: -99, target: -41, pinned: false, archived: true)
        ]
        return snapshot
    }

    // MARK: - 每日节奏

    private enum Kind {
        case math, exercises, errors, vocabulary, reading, listening, translation, coding, book, review, misc
        var categoryIndex: Int {
            switch self {
            case .math, .exercises, .errors: 0
            case .vocabulary, .reading, .listening, .translation: 1
            case .coding: 2
            case .book: 3
            case .review, .misc: 4
            }
        }
    }

    private struct Block {
        var minute: Int
        var kind: Kind
        var duration: ClosedRange<Int>
    }

    private static func dayPlan(offset: Int, day: CalendarDay, random: inout SampleRandom) -> [Block] {
        let roll = random.int(0...99)
        let rest = offset > 0 && ((day.daysSinceMonday == 6 && roll < 55) || roll < 8 || [17, 18, 54].contains(offset))
        guard !rest else { return [] }
        let low = roll < 23
        let late = roll >= 23 && roll < 39
        var result: [Block] = []
        func block(_ minute: Int, _ kind: Kind, _ duration: ClosedRange<Int>) {
            result.append(Block(minute: minute + random.int(-23...26), kind: kind, duration: duration))
        }
        if low {
            block(random.int(16...20) * 60, .vocabulary, 14...31)
            if random.chance(76) { block(21 * 60, .errors, 24...57) }
        } else {
            if !late {
                block(9 * 60 + 5, .vocabulary, 18...32)
                block(10 * 60, .math, 52...94)
            }
            block(late ? 14 * 60 + 25 : 13 * 60 + 45, .exercises, 48...105)
            block(16 * 60, random.chance(58) ? .reading : .listening, 32...69)
            if random.chance(70) { block(19 * 60 + 20, .coding, 46...108) }
            if random.chance(62) { block(21 * 60 + 20, .errors, 31...77) }
            if random.chance(31) { block(22 * 60 + 35, .book, 18...39) }
            if roll >= 87 && offset > 0 {
                block(23 * 60 + 30, random.chance(65) ? .coding : .translation, 51...92)
            }
        }
        if day.daysSinceMonday == 5 && !low { block(20 * 60 + 25, .review, 18...38) }
        if random.chance(12) { block(17 * 60 + 35, .misc, 9...22) }
        return result.sorted { $0.minute < $1.minute }
    }

    // MARK: - 连续学习内容

    private static let mathTopics = [
        ("函数与基础", "定义域和值域", "反函数的取值范围"),
        ("数列极限", "单调有界准则", "夹逼准则的适用条件"),
        ("函数极限", "等价无穷小替换", "含参极限的分情况讨论"),
        ("连续与间断点", "左右极限", "分段函数在连接处的连续性"),
        ("导数定义", "导数定义式", "可导与连续的关系"),
        ("复合函数求导", "链式法则", "对数求导中的定义域"),
        ("隐函数与参数方程", "隐函数求导", "参数方程的二阶导数"),
        ("微分与导数应用", "微分近似", "近似值与误差的区分")
    ]

    private static func task(for kind: Kind, progression: Int,
                             random: inout SampleRandom) -> (title: String, note: String) {
        let phase = min(mathTopics.count - 1, progression / 15)
        let topic = mathTopics[phase]
        let exercise = progression % 15 * 3 + random.int(1...4)
        let article = progression / 2 + 1
        switch kind {
        case .math:
            let outcome = ["跟着推了一遍，再关掉讲解独立写。", "前半段理解了，后面的条件还需要再核对。", "回放了两次推导，把漏掉的前提补到页边。"]
            return ("高等数学 · \(topic.0)", "继续\(topic.1)。\(random.pick(outcome)) 下一次从\(topic.2)继续。")
        case .exercises:
            let count = random.int(5...11)
            let mistakes = random.int(1...3)
            return ("高数课后练习 · \(topic.0)", "做第 \(exercise)–\(exercise + count - 1) 题，\(mistakes) 题重算。卡住的是\(topic.2)，先画条件再列式比较清楚。")
        case .errors:
            let result = random.pick(["遮住答案重做，第二次才发现符号抄反了。", "第一遍还是沿用了上次的错误思路，拆开步骤后做对。", "能独立完成了，把仍然犹豫的条件圈出来。", "一道题花了比预计更多的时间，先保留草稿，明天再看。"])
            return ("高数错题复盘", "复查\(topic.1)和\(topic.2)。\(result)")
        case .vocabulary:
            return ("英语词汇 · 间隔复习", "复习 \(random.int(58...116)) 个旧词，新增 \(random.int(8...23)) 个。\(random.pick(["易混词放到例句里记。", "只认得词形的几项还要明天再测。", "听了读音再拼写，比只看中文释义稳一些。", "今天状态一般，错词没有继续往下堆。 "]))")
        case .reading:
            return ("英语阅读 · 真题精读", "第 \(article) 篇，先限时做题，\(random.int(3...5))/5。长难句拆出主干后再对译；干扰项问题在\(random.pick(["范围扩大", "因果倒置", "偷换主体", "把推测写成确定事实"]))。")
        case .listening:
            return ("英语听力 · 精听与跟读", "第 \(article) 组材料。第一遍漏了转折后的信息，分句听写后再跟读。\(random.pick(["连读部分仍需放慢一遍。", "最后正常速度能跟上大意。", "数字和专有名词还有两处没听清。 "]))")
        case .translation:
            return ("英语翻译 · 句子改写", "把今天阅读的 \(random.int(3...6)) 个长句改写一遍。删掉照搬中文语序的部分，明天检查冠词和时态。")
        case .coding:
            let projects = [
                ("学习工具 · 原型与数据结构", "把记录与片段拆开，先把暂停继续的时间关系画清楚"),
                ("学习工具 · 计时与持久化", "复查保存失败的回滚路径，重启后读到的状态要一致"),
                ("FocusDesk · 记录与统计", "核对跨夜记录的日期归属，原始片段不能因为筛选被改写"),
                ("FocusDesk · 界面与提醒", "检查浮窗焦点、提醒阈值和键盘操作，缩小窗口再走一遍")
            ]
            let project = projects[min(projects.count - 1, progression / 30)]
            let results = ["主路径通过，留一个边界明天补。", "定位到一处重复刷新，删掉后再测。", "先写最小复现，今天没有急着改完。", "修改后重跑相关用例，再看一次实际界面。", "中途绕了远路，回到现有接口后改动少了很多。"]
            return (project.0, "\(project.1)。\(random.pick(results))")
        case .book:
            let books = ["《深度工作》", "《刻意练习》", "《程序员修炼之道》", "《深度工作》二读"]
            let page = 12 + progression % 30 * 5
            return ("阅读 · \(books[min(3, progression / 30)])", "读第 \(page)–\(page + random.int(7...16)) 页。只摘一条能试的做法：\(random.pick(["开始前写清本次产出", "把容易分心的入口先关掉", "用错题暴露真正不会的部分", "结束前记下下次的起点"]))。")
        case .review:
            return ("周复盘与下周安排", "先看这一周真正完成的记录。数学的难点仍在\(topic.2)；下周留两次重做，不再把每天排满。")
        case .misc:
            return (random.pick(["整理桌面与草稿", "核对课程安排", "整理下载的课件"]), "把散落的材料按本周的学习顺序放好，结束后直接回到练习。")
        }
    }

    // MARK: - 当前状态与计划

    private static func addRecentSession(to snapshot: inout WorkspaceSnapshot, now: Date,
                                         boundary: DayBoundary, random: inout SampleRandom) {
        let today = boundary.day(containing: now)
        let dayStart = boundary.start(of: today)
        guard now.timeIntervalSince(dayStart) >= 20 * 60 else { return }
        let last = snapshot.sessions.flatMap(\.segments).compactMap(\.endedAt).max() ?? dayStart
        let start = max(dayStart.addingTimeInterval(60), max(last.addingTimeInterval(5 * 60), now.addingTimeInterval(-68 * 60)))
        let end = now.addingTimeInterval(-8 * 60 - Double(random.int(5...55)))
        guard end.timeIntervalSince(start) >= 8 * 60 else { return }
        var session = SessionRecord(title: "高数错题复盘", categoryID: snapshot.categories[0].id,
            note: "[模拟数据] 刚重做微分近似的两道例题。第二题把增量和微分混在一起了，已把式子分开。休息后从第三题继续。",
            status: .paused, createdAt: start, updatedAt: end)
        if end.timeIntervalSince(start) > 32 * 60 {
            let midpoint = start.addingTimeInterval(end.timeIntervalSince(start) * 0.46)
            session.segments = [SegmentRecord(sessionID: session.id, startedAt: start, endedAt: midpoint),
                SegmentRecord(sessionID: session.id, startedAt: midpoint.addingTimeInterval(5 * 60 + 17), endedAt: end)]
        } else { session.segments = [SegmentRecord(sessionID: session.id, startedAt: start, endedAt: end)] }
        snapshot.sessions.append(session)
        snapshot.recovery = RecoveryRecord(sessionID: session.id, lastConfirmedAt: end, cleanExit: true)
        if !snapshot.arrivals.contains(where: { $0.day == today }) {
            snapshot.arrivals.append(ArrivalRecord(day: today, arrivedAt: max(dayStart, start.addingTimeInterval(-17 * 60))))
        }
    }

    private static func countdown(_ title: String, today: CalendarDay, start: Int, target: Int,
                                  pinned: Bool = true, archived: Bool = false) -> CountdownRecord {
        CountdownRecord(title: title, startDay: today.adding(days: start), targetDay: today.adding(days: target),
                        isPinned: pinned, isArchived: archived)
    }
}

private struct SampleRandom {
    private var state: UInt64 = 0x4644534B_20261110
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return range.lowerBound + Int((state >> 32) % UInt64(range.count))
    }
    mutating func chance(_ percent: Int) -> Bool { int(0...99) < percent }
    mutating func pick<T>(_ values: [T]) -> T { values[int(0...(values.count - 1))] }
}
