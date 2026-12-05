# frozen_string_literal: true

require_relative "test_helper"

class PascalTest < Minitest::Test
  include OpenApiPascal

  def test_string_literals_double_quotes
    assert_equal "'it''s'", Pascal.string_expr("it's")
    assert_equal "''", Pascal.string_expr("")
  end

  def test_non_ascii_becomes_widechar_and_control_characters_char_codes
    assert_equal "'a' + WideChar(233) + 'b'", Pascal.string_expr("aéb")
    assert_equal "'a'#10'b'", Pascal.string_expr("a\nb")
    assert_equal "'' + WideChar(55357) + WideChar(56832)", Pascal.string_expr("\u{1F600}")
    assert_equal "'#1'#10", Pascal.string_expr("#1\n")
    assert_equal "'' + WideChar(8364)", Pascal.string_expr("€")
  end

  def test_long_strings_are_split_into_short_literals
    text = "x" * 500
    expr = Pascal.string_expr(text, indent: 4, chunk: 100)
    lines = expr.split("\n")
    assert_equal 5, lines.size
    assert lines.all? { |l| l.length < 120 }
    assert_equal text, expr.scan(/'(x+)'/).flatten.join
  end

  def test_doc_text_is_one_line_of_ascii
    assert_equal "The company's name. More text here.", Pascal.doc_text("The  company's name.\n\nMore `text` here.")
    assert_equal "Cafe", Pascal.doc_text("Caf\u00e9")
    assert_equal "Strasse - \"quoted\" it's 5 EUR...", Pascal.doc_text("Stra\u00dfe \u2013 \u201cquoted\u201d it\u2019s 5 \u20ac\u2026")
    assert_equal "Use e.g. a port.", Pascal.first_sentence("Use e.g. a port. More.")
    assert_equal "Takes i.e. this, etc. and 3.5 units.", Pascal.first_sentence("Takes i.e. this, etc. and 3.5 units. Next.")
    assert_nil Pascal.doc_text("   ")
    assert_nil Pascal.doc_text(nil)
    assert Pascal.doc_text("word " * 1000).length <= 1500
    assert_equal "The company's name.", Pascal.first_sentence("The company's name. More text here.")
  end

  def test_xml_doc_escapes_and_wraps
    assert_equal ["  /// <summary>A &amp; B &lt;c&gt;</summary>"], Pascal.xml_doc(2, summary: "A & B <c>")
    lines = Pascal.xml_doc(4, summary: "word " * 40, params: [["Id", "The id"], ["Skipped", nil]])
    assert_equal "    /// <summary>", lines.first
    assert_equal "    /// </summary>", lines[lines.index { |l| l.include?("word") } + lines.count { |l| l.include?("word") }]
    assert lines.all? { |l| l.length <= 100 }
    assert_equal '    /// <param name="Id">The id</param>', lines.last
    assert_empty Pascal.xml_doc(4)
  end
end
