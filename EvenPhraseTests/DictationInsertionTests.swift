import XCTest

final class DictationInsertionTests: XCTestCase {
  func testDictationSpacingPreservesTextBoundaries() {
    XCTAssertEqual(
      DictationText.forInsertion("Intro.", before: nil, after: "Existing text", selection: nil),
      "Intro. ")
    XCTAssertEqual(
      DictationText.forInsertion("review", before: "café", after: nil, selection: nil), " review")
    XCTAssertEqual(
      DictationText.forInsertion("Écouter", before: "Résumé fini.", after: nil, selection: nil),
      " Écouter")
    XCTAssertEqual(
      DictationText.forInsertion("big", before: "Hello ", after: "world", selection: nil), "big ")
    XCTAssertEqual(
      DictationText.forInsertion("word", before: "One", after: ".", selection: nil), " word")
    XCTAssertEqual(
      DictationText.forInsertion("done", before: "un", after: "ly", selection: "usual"), "done")
    XCTAssertEqual(
      DictationText.forInsertion("break", before: "un", after: "able", selection: nil), "break")
    XCTAssertEqual(
      DictationText.forInsertion("你好", before: "再见", after: "世界", selection: nil), "你好")
    XCTAssertEqual(
      DictationText.forInsertion("ครับ", before: "สวัสดี", after: nil, selection: nil), "ครับ")
  }
}
