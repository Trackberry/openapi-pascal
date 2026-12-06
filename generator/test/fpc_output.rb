# frozen_string_literal: true

# What counts as a problem in the output of the Free Pascal compiler (-vewh). Keep in step with
# scripts/check-fpc-output.sh: warnings, hints, errors and fatals fail; the two hints about
# reading the configuration file are fine, and so are notes (the RTL's generics units report
# "marked as inline is not inlined" at every specialization).
module FpcOutput
  module_function

  def problems(output)
    output.lines.grep(/(Warning|Hint|Error|Fatal):/).reject { |l| l.include?("reading config file") }.map(&:strip)
  end
end
