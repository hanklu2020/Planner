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
        let prose = "沿著小徑往上走，風把草葉吹得一邊倒。到了山頂才發現，雲後還藏著另一座山。回家路上買了兩個麵包，留一個給明天。"
        var doc = PlannerDocument()
        for i in 1...4 {
            var e = JournalEntry(text:i == 1 ? "清晨出發。\u{fffc}" + String(repeating:prose,count:4) : prose,day:"2026-11-0"+String(i))
            if i == 1 { e.images = [JournalImage(jpeg:bytes)] }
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
