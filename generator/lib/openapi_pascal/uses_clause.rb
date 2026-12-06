# frozen_string_literal: true

module OpenApiPascal
  # Builds the uses clause of a generated unit from what its text refers to, so no unit is listed
  # that the unit does not use (Free Pascal reports those as hints). RTL units are listed by their
  # short names and get the System. prefix on Delphi.
  module UsesClause
    PLACEHOLDER = "@@USES@@\n"

    module_function

    # +rtl+ and +runtime+ are [[unit, pattern], ...]: a unit is used when its pattern matches the
    # +body+. +own+ units (the models unit) are always listed when +own_pattern+ matches.
    def render(body, rtl:, runtime:)
      # comment lines (doc comments, the header, the list of skipped operations) do not use a unit
      code = body.gsub(%r{^[ \t]*//[^\n]*\n}, "")
      rtl_units = rtl.select { |_, pattern| code.match?(pattern) }.map(&:first)
      runtime_units = runtime.select { |_, pattern| code.match?(pattern) }.map(&:first)
      return "" if rtl_units.empty? && runtime_units.empty?

      lines = ["uses"]
      unless rtl_units.empty?
        lines << "{$IFDEF FPC}" << "  #{rtl_units.join(', ')}," << "{$ELSE}" <<
          "  #{rtl_units.map { |u| "System.#{u}" }.join(', ')}," << "{$ENDIF}"
      end
      if runtime_units.empty?
        # the last RTL line must end the clause
        lines[-4] = lines[-4].sub(/,\z/, ";")
        lines[-2] = lines[-2].sub(/,\z/, ";")
      else
        lines << "  #{runtime_units.join(', ')};"
      end
      "#{lines.join("\n")}\n\n"
    end
  end
end
