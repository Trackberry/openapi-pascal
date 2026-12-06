# frozen_string_literal: true

module OpenApiPascal
  # Low-level text helpers for emitting Pascal source.
  module Pascal
    module_function

    # A Pascal string expression for +text+, ASCII only (control characters
    # become #nn, non-ASCII characters WideChar(n) UTF-16 code units). Long strings are split into
    # several literals joined with + so no source line gets near the old
    # 1023 character limit of Delphi.
    def string_expr(text, indent: 4, chunk: 120)
      chars = text.to_s.chars
      return "''" if chars.empty?

      parts = chars.each_slice(chunk).map { |slice| literal(slice.join) }
      return parts.first if parts.size == 1

      pad = " " * indent
      parts.join(" +\n#{pad}")
    end

    # Printable ASCII and control characters become quoted text and #nn
    # (below 128 the byte and the code point agree). Everything else becomes
    # WideChar(n) UTF-16 code units joined with +: FPC reads #nnn below 256 as
    # a byte in the source code page, so '#233' would not be U+00E9 there,
    # while WideChar(233) means the same code unit on FPC and Delphi, and is
    # still a constant expression.
    def literal(text)
      tokens = [] # [:text, "ab"], [:code, 10] or [:wide, 233]
      buffer = +""
      flush = lambda do
        tokens << [:text, buffer] unless buffer.empty?
        buffer = +""
      end
      text.each_char do |ch|
        code = ch.ord
        if code >= 32 && code <= 126
          buffer << (ch == "'" ? "''" : ch)
        elsif code < 128
          flush.call
          tokens << [:code, code]
        else
          flush.call
          utf16(code).each { |unit| tokens << [:wide, unit] }
        end
      end
      flush.call
      join_tokens(tokens)
    end

    # Quoted text and #nn tokens that touch form one Pascal literal ('a'#10'b');
    # WideChar calls are added with +. A leading WideChar gets '' + so the
    # constant is a string, not a Char.
    def join_tokens(tokens)
      pieces = []
      tokens.each do |kind, value|
        if kind == :wide
          pieces << "WideChar(#{value})"
        else
          chunk = kind == :text ? "'#{value}'" : "##{value}"
          if pieces.last && !pieces.last.start_with?("WideChar")
            pieces[-1] = pieces.last + chunk
          else
            pieces << chunk
          end
        end
      end
      return "''" if pieces.empty?

      pieces.unshift("''") if pieces.first.start_with?("WideChar")
      pieces.join(" + ")
    end

    def utf16(code)
      return [code] if code < 0x10000

      code -= 0x10000
      [0xD800 + (code >> 10), 0xDC00 + (code & 0x3FF)]
    end

    # One short line of ASCII for a // comment: first sentence, whitespace
    # collapsed, markdown backticks dropped.
    def comment_text(text, limit: 150)
      return nil if text.nil?

      flat = text.to_s.gsub(/[^\x00-\x7f]/) { |c| TRANSLITERATIONS.fetch(c, c) }
      flat = flat.unicode_normalize(:nfkd).encode("ASCII", undef: :replace, invalid: :replace, replace: "")
      flat = flat.delete("`").gsub(/\s+/, " ").strip
      return nil if flat.empty?

      sentence = flat[/\A.*?[.!?](?=\s|\z)/] || flat
      sentence = sentence[0, limit - 3].rstrip + "..." if sentence.length > limit
      sentence
    end

    # The text of a description as one line of ASCII for documentation comments: whitespace
    # collapsed, markdown backticks dropped, non-ASCII characters transliterated or dropped
    # (the same rule as comment_text), cut at +limit+ characters. nil when nothing is left.
    # What NFKD does not turn into plain ASCII: written out instead of dropped.
    TRANSLITERATIONS = {
      "\u00df" => "ss", "\u00e6" => "ae", "\u00c6" => "AE", "\u0153" => "oe", "\u0152" => "OE",
      "\u00f8" => "o", "\u00d8" => "O", "\u0111" => "d", "\u0110" => "D", "\u0142" => "l", "\u0141" => "L",
      "\u00f0" => "d", "\u00fe" => "th",
      "\u2018" => "'", "\u2019" => "'", "\u201a" => "'", "\u201b" => "'",
      "\u201c" => '"', "\u201d" => '"', "\u201e" => '"',
      "\u2010" => "-", "\u2011" => "-", "\u2012" => "-", "\u2013" => "-", "\u2014" => "-", "\u2212" => "-",
      "\u2026" => "...", "\u20ac" => "EUR", "\u00a3" => "GBP", "\u00a5" => "JPY", "\u00a0" => " ",
      "\u2022" => "*", "\u00b7" => "*", "\u00d7" => "x", "\u2192" => "->", "\u2190" => "<-"
    }.freeze

    def doc_text(text, limit: 1500)
      return nil if text.nil?

      flat = text.to_s.gsub(/[^\x00-\x7f]/) { |c| TRANSLITERATIONS.fetch(c, c) }
      flat = flat.unicode_normalize(:nfkd).encode("ASCII", undef: :replace, invalid: :replace, replace: "")
      flat = flat.delete("`").gsub(/\s+/, " ").strip
      return nil if flat.empty?

      flat = flat[0, limit - 3].rstrip + "..." if flat.length > limit
      flat
    end

    # Text for a // comment line (the generated-by header, the list of unmapped operations): one
    # line of ASCII, with no line break, braces or control characters whatever the spec says.
    def comment_line(text)
      flat = text.to_s.gsub(/[^\x00-\x7f]/) { |c| TRANSLITERATIONS.fetch(c, c) }
      flat = flat.unicode_normalize(:nfkd).encode("ASCII", undef: :replace, invalid: :replace, replace: "")
      flat.tr("{}", "()").gsub(/[[:cntrl:]\s]+/, " ").strip
    end

    # The first sentence of a doc_text. A full stop after an abbreviation (e.g., i.e., etc., vs.)
    # does not end it; neither does one inside a number (3.5 has no space after the point).
    def first_sentence(text)
      return text unless text

      pos = 0
      while (m = /[.!?](?=\s|\z)/.match(text, pos))
        head = text[0, m.begin(0)]
        return text[0, m.end(0)] unless m[0] == "." && head.match?(/(?:\A|\W)(?:e\.g|i\.e|etc|vs|cf|approx|incl|no)\z/i)

        pos = m.end(0)
      end
      text
    end

    def xml_escape(text)
      text.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
    end

    # Delphi XMLDoc lines (/// comments, shown by Help Insight and Lazarus) for one declaration:
    # <summary>, optional <remarks> and one <param> per [name, text] pair. +summary+ and the other
    # texts are doc_text results (plain ASCII, escaped here). Empty array when there is nothing to say.
    def xml_doc(indent, summary: nil, remarks: nil, params: [], width: 100)
      pad = " " * indent
      blocks = []
      blocks << ["summary", nil, summary] if summary
      blocks << ["remarks", nil, remarks] if remarks
      params.each { |name, text| blocks << ["param", name, text] if text }
      blocks.flat_map do |tag, name, text|
        open_tag = name ? "<#{tag} name=\"#{name}\">" : "<#{tag}>"
        body = xml_escape(text)
        one_line = "#{pad}/// #{open_tag}#{body}</#{tag}>"
        if one_line.length <= width
          [one_line]
        else
          ["#{pad}/// #{open_tag}"] + wrap_words(body, width - indent - 4).map { |l| "#{pad}/// #{l}" } +
            ["#{pad}/// </#{tag}>"]
        end
      end
    end

    # Greedy word wrap.
    def wrap_words(text, width)
      lines = []
      line = +""
      text.split(" ").each do |word|
        if !line.empty? && line.length + 1 + word.length > width
          lines << line
          line = +""
        end
        line << " " unless line.empty?
        line << word
      end
      lines << line unless line.empty?
      lines
    end

    # Wraps a comma separated list of items over several lines.
    def wrap_items(items, indent:, width: 100, sep: ", ")
      lines = []
      line = +""
      items.each_with_index do |item, i|
        piece = i == items.size - 1 ? item : "#{item}#{sep.rstrip}"
        if !line.empty? && (indent + line.length + 1 + piece.length) > width
          lines << line
          line = +""
        end
        line << " " unless line.empty?
        line << piece
      end
      lines << line unless line.empty?
      lines.map { |l| (" " * indent) + l }
    end
  end
end
