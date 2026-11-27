import XCTest

final class DictationInsertionTests: XCTestCase {
  func testDictationSpacingPreservesTextBoundaries() {
    XCTAssertEqual(
      DictationInsertion.text("Intro.", before: nil, after: "Existing text", selection: nil),
      "Intro. ")
    XCTAssertEqual(
      DictationInsertion.text("review", before: "café", after: nil, selection: nil), " review")
    XCTAssertEqual(
      DictationInsertion.text("Écouter", before: "Résumé fini.", after: nil, selection: nil),
      " Écouter")
    XCTAssertEqual(
      DictationInsertion.text("big", before: "Hello ", after: "world", selection: nil), "big ")
    XCTAssertEqual(
      DictationInsertion.text("word", before: "One", after: ".", selection: nil), " word")
    XCTAssertEqual(
      DictationInsertion.text("done", before: "un", after: "ly", selection: "usual"), "done")
    XCTAssertEqual(
      DictationInsertion.text("break", before: "un", after: "able", selection: nil), "break")
    XCTAssertEqual(DictationInsertion.text("你好", before: "再见", after: "世界", selection: nil), "你好")
    XCTAssertEqual(
      DictationInsertion.text("ครับ", before: "สวัสดี", after: nil, selection: nil), "ครับ")
  }
}
