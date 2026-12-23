import XCTest
import UIKit
import PDFKit
@testable import Planner

final class CycleTests: XCTestCase {
    func testCalendarAndQuota() throws {
        for (p,d,label) in [(59,0,"2026-10-05"),(60,0,"2026-11-16"),(60,41,"2026-12-27"),(61,0,"2026-12-28"),(61,41,"2027-02-07")] {
            let date = CycleDay.date(p,d)
            XCTAssertEqual(PlannerDates.text(date,"yyyy-MM-dd"),label)
            XCTAssertEqual(CycleDay(date).period,p)
            XCTAssertEqual(CycleDay(date).offset,d)
        }
        var doc = PlannerDocument()
        let g = Goal(cycle:GoalCycle(period:60,kind:.frequency,quota:2))
        doc.goals = [g]
        let end = CycleDay(CycleDay.date(60,41))
        for (w,n) in [1,3,2,0,2,4].enumerated() {
            for d in 0..<n { doc.record(g.id,day:w*7+d,change:0,today:end) }
        }
        let c = try XCTUnwrap(doc.goals.first?.cycle)
        XCTAssertEqual(c.average(end),2)
        XCTAssertEqual(c.count,c.total)
        doc.record(g.id,day:41,change:0,today:end)
        XCTAssertEqual(doc.goals[0].cycle?.count,13)
        XCTAssertEqual(try Edition.unpack(Edition.pack(doc)),doc)
    }
    func testLinkedDaysAndHistory() throws {
        let f = Goal(cycle:GoalCycle(period:60,kind:.frequency,quota:5))
        let g = Goal(cycle:GoalCycle(period:60,quota:22,unit:"章",linked:f.id))
        var doc = PlannerDocument()
        doc.goals = [f,g]
        let today = CycleDay(CycleDay.date(60,2))
        doc.record(g.id,day:0,change:1,today:today)
        doc.record(g.id,day:0,change:1,today:today)
        doc.record(f.id,day:1,change:0,today:today)
        doc.record(g.id,day:3,change:1,today:today)
        XCTAssertEqual(doc.goals[1].cycle?.units,[0,0])
        for _ in 0...2 { doc.record(g.id,day:0,change:-1,today:today) }
        XCTAssertEqual(doc.goals[0].cycle?.days,[0,1])
        XCTAssertEqual(doc.goals[1].cycle?.count,0)
        doc.record(f.id,day:0,change:0,today:today)
        XCTAssertEqual(doc.goals[0].cycle?.days,[1])
        XCTAssertNil(try JSONDecoder().decode(Goal.self,from:JSONEncoder().encode(Goal())).cycle)
        let habit = GoalCycle(period:60,kind:.habit,week:1,weekdays:[0,1])
        XCTAssertFalse(habit.includes(0)); XCTAssertTrue(habit.includes(7)); XCTAssertFalse(habit.includes(9))
    }
    func testStarOnOtherDay() throws {
        let date = CycleDay.date(62,1)
        var task = PlannerTask()
        task.schedule = Schedule(date)
        task.focusDate = date
        XCTAssertTrue(task.isDayFocus)
        task.focusDate = nil
        XCTAssertFalse(task.isDayFocus)
    }
    func testPrintWrap() throws {
        let size = CGSize(width:540,height:360)
        let image = UIGraphicsImageRenderer(size:size).image { context in
            UIColor(red:0.84,green:0.92,blue:0.95,alpha:1).setFill()
            context.fill(CGRect(origin:.zero,size:size))
            UIColor.systemOrange.setFill()
            context.cgContext.fillEllipse(in:CGRect(x:345,y:65,width:80,height:80))
            UIColor(red:0.18,green:0.43,blue:0.34,alpha:1).setFill()
            for x in stride(from:-100,through:500,by:160) {
                context.cgContext.fillEllipse(in:CGRect(x:CGFloat(x),y:CGFloat(160+x/10),width:290,height:280))
            }
        }
        let bytes = try XCTUnwrap(image.jpegData(compressionQuality:0.9))
        let entries = [
            "清晨出發。\u{fffc}沿著小徑往上走，風把草葉吹得一邊倒。到了山頂才發現，雲後還藏著另一座山。我把背包放在石頭上，坐下來慢慢喝水。山腳的房子一間接著一間亮了起來，遠處有人推著車沿河走，過橋以後就看不見了。\n回程走了另一條路。在麵包店門前等第一盤出爐，手心被紙袋燙得暖暖的。買了兩個，留一個給明天。回到家才想起，這是第一次走完全程都沒有看手錶。",
            "早餐把昨天的麵包烤熱，抹一層薄薄的奶油。把窗邊那張堆著書的小桌清出來，終於有地方可以坐著寫字。",
            "傍晚下了一場大雨。躲在車站讀了幾頁書，雨停了還捨不得走。回家把喜歡的一段抄在筆記本裡。",
            "打電話給家人，聊起小時候一起走過的山路。我記得那座橋是紅的，大家卻都說是木頭的。約好下次回去一起找找看。",
            "下班繞到河邊。橋下有人練習吹長笛，來來回回只吹四個小節。走到對岸時，終於聽見完整的一句。",
            "晚餐煮了番茄湯，盛出一碗送給隔壁鄰居。收回碗時，裡面多了三顆橘子。",
            "把這週的照片洗出來，選了一張貼在桌前。背面寫下那天的日期和走過的路線。下次想從另一側上山。"
        ]
        var doc = PlannerDocument()
        for (index,body) in entries.enumerated() {
            var e = JournalEntry(text:body,day:"2026-11-0"+String(index+1))
            if index == 0 { e.images = [JournalImage(jpeg:bytes)] }
            doc.journal.append(e)
        }
        let pdf = try Book.journal("2026").render(doc)
        let book = try XCTUnwrap(PDFDocument(data:pdf))
        XCTAssertTrue(book.string?.contains("清晨") == true)
        XCTAssertEqual(book.pageCount,1)
        try pdf.write(to:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("WrappedJournal.pdf"))
    }
}

extension CycleTests {
    func testRecoveryReleasesDiskAndRetainsSharedPicture() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let vault = SQLiteVault(directory:folder)
        let today = CycleDay.date(61,0)
        let shared = Data(repeating:123,count:200000)
        var doc = PlannerDocument()
        doc.journal = [
            JournalEntry(text:"Old\u{fffc}\u{fffc}",images:[JournalImage(jpeg:shared),JournalImage(jpeg:Data(repeating:32,count:1000000))],day:"2026-01-03"),
            JournalEntry(text:"Recent\u{fffc}",images:[JournalImage(jpeg:shared)],day:"2026-12-27")
        ]
        try vault.save(doc)
        func size() throws -> Int { try Data(contentsOf:vault.file).count }
        let before = try size()
        let local = try doc.releasingVerified(doc,today:today,verifiedBooks:["2026"],pending:false,editing:false)
        try vault.save(local)
        let after = try size()
        XCTAssertLessThan(after,before-800000)
        XCTAssertEqual(try vault.load()?.journal.last,doc.journal.last)
        print("ARCHIVE_DISK_BYTES",before,after)
    }
}
