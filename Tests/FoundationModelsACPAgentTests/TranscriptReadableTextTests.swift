import Foundation
import Testing

@testable import FoundationModelsACPAgent

/// The readable text of the transcript search (``TranscriptReadableText``): JSON gives its
/// unescaped string values, Markdown gives plain text, and a URL gives its host. All texts are
/// synthetic.
@Suite struct TranscriptReadableTextTests {
  /// A JSON object gives its string values with no key, no quote and no escape, and a URL
  /// gives its host.
  @Test func aJSONObjectGivesItsStringValues() {
    let text = #"[{"title":"Harbor Affairs","url":"https:\/\/news.example.com\/2026\/harbor\/quillon-story","rank":3,"fresh":true}]"#

    #expect(TranscriptReadableText.readable(text) == "Harbor Affairs\nnews.example.com")
  }

  /// JSON in a string value of JSON gives the string values of the inner JSON.
  @Test func jsonInAJSONStringGivesTheInnerValues() {
    let text = #"{"output":"{\n \"results\": [{\"snippet\": \"has ties to the shipbuilder\",\n \"url\": \"https:\/\/www.example.org\/a\/b\"}]}"}"#

    #expect(
      TranscriptReadableText.readable(text) == "has ties to the shipbuilder\nwww.example.org")
  }

  /// JSON in a string value of JSON gives its string values at each level: no number of levels
  /// is too deep, and no key of a deep level is in the text.
  @Test(arguments: [1, 6, 12])
  func jsonAtEachLevelGivesTheInnerValue(levels: Int) throws {
    var text = "ties to the shipbuilder"
    for _ in 0..<levels {
      text = String(decoding: try JSONEncoder().encode(["output": text]), as: UTF8.self)
    }

    #expect(TranscriptReadableText.readable(text) == "ties to the shipbuilder")
  }

  /// JSON that a cut made incomplete gives its string values up to the cut.
  @Test func cutJSONGivesTheValuesUpToTheCut() {
    let text = #"{"items":["alpha beta","gamma del"#

    #expect(TranscriptReadableText.readable(text) == "alpha beta\ngamma del")
  }

  /// The escapes of JSON become their characters, also a surrogate pair.
  @Test func jsonEscapesBecomeTheirCharacters() {
    let text = #"{"a":"café 😀 \"quoted\" a\/b"}"#

    #expect(TranscriptReadableText.readable(text) == "café 😀 \"quoted\" a/b")
  }

  /// Text before and after a JSON value stays, and the JSON value gives its string values.
  @Test func textAroundJSONStays() {
    let text = #"Result: {"name":"quillon"} done."#

    #expect(TranscriptReadableText.readable(text) == "Result:\nquillon\ndone.")
  }

  /// Markdown emphasis, links and images become plain text, and a URL becomes its host.
  @Test func markdownBecomesPlainText() {
    let text =
      "Growth was **12.7%** for __Quillon__ in *this* [report](https://example.com/r?x=1) "
      + "and ![a chart](https://img.example.com/c.png), see https://docs.example.net/path/page."

    #expect(
      TranscriptReadableText.readable(text)
        == "Growth was 12.7% for Quillon in this report and a chart, see docs.example.net.")
  }

  /// The line marks of Markdown go away: headings, quotes, bullets, code fences, inline code,
  /// table rules and table pipes.
  @Test func markdownLineMarksGoAway() {
    let text = """
      ## Summary
      > a quote
      - first item
      ```swift
      let x = `value`
      ```
      | Name | Share |
      |---|---:|
      | Quillon | 12% |
      """

    #expect(
      TranscriptReadableText.readable(text)
        == "Summary\na quote\nfirst item\nlet x = value\nName Share\nQuillon 12%")
  }

  /// A word with an underscore in it and a bracket of a Markdown link are not JSON and not
  /// emphasis.
  @Test func snakeCaseAndLinkBracketsStay() {
    let text = "Call read_file_now with [[note]] and [x]"

    #expect(TranscriptReadableText.readable(text) == "Call read_file_now with [[note]] and [x]")
  }

  /// JSON values that are only numbers and literals give no text.
  @Test func jsonWithNoStringGivesNoText() {
    #expect(TranscriptReadableText.readable(#"{"exitCode":0,"ok":true,"values":[1,2,3]}"#).isEmpty)
  }
}
