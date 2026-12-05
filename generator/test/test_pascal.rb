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

  def test_comment_text_is_one_ascii_sentence
    assert_equal "The company's name.", Pascal.comment_text("The company's name. More text here.")
    assert_equal "Caf", Pascal.comment_text("Café"[0, 3])
    assert_nil Pascal.comment_text("   ")
    assert Pascal.comment_text("word " * 100).length <= 150
  end
end
