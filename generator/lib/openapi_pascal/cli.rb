# frozen_string_literal: true

require "optparse"

module OpenApiPascal
  module CLI
    module_function

    def run(argv, out: $stdout, err: $stderr)
      return run_runtime(argv.drop(1), out: out, err: err) if argv.first == "runtime"

      options = { class_prefix: "T", runtime_namespace: Q::DEFAULT_NAMESPACE }
      parser = OptionParser.new do |o|
        o.banner = "Usage: openapi-pascal --input FILE --output DIR --unit-prefix NAME [options]"
        o.on("--input FILE", "OpenAPI 3.0/3.1 description (.json, .yaml or .yml)") { |v| options[:input] = v }
        o.on("--output DIR", "Directory for the generated units") { |v| options[:output] = v }
        o.on("--unit-prefix NAME", "Unit name prefix, e.g. Trackberry gives Trackberry.Models.pas") { |v| options[:unit_prefix] = v }
        o.on("--class-prefix PREFIX", "Class name prefix (default T)") { |v| options[:class_prefix] = v }
        o.on("--runtime-namespace NAME", "Unit name prefix of the runtime the code uses (default OpenApi); " \
                                          "see the runtime subcommand") { |v| options[:runtime_namespace] = v }
        o.on("--header-comment TEXT", "Extra comment line(s) after the generated-by header") { |v| options[:header_comment] = v }
        o.on("--version") { out.puts VERSION; return 0 }
        o.on("-h", "--help") { out.puts o; return 0 }
      end
      parser.parse!(argv)
      missing = %i[input output unit_prefix].reject { |k| options[k] }
      unless missing.empty?
        err.puts "missing: #{missing.map { |k| "--#{k.to_s.tr('_', '-')}" }.join(', ')}"
        err.puts parser
        return 2
      end

      spec = Spec.load_file(options[:input])
      gen = Generator.new(spec, unit_prefix: options[:unit_prefix], class_prefix: options[:class_prefix],
                                header_comment: options[:header_comment],
                                runtime_namespace: options[:runtime_namespace])
      gen.write(options[:output]).each { |name| out.puts File.join(options[:output], name) }
      gen.skipped_operations.each { |op| err.puts "skipped #{op.http} #{op.path}: #{op.skip_reason}" }
      0
    rescue OptionParser::ParseError, Error, Errno::ENOENT, JSON::ParserError, Psych::SyntaxError => e
      err.puts "openapi-pascal: #{e.message}"
      1
    end

    # openapi-pascal runtime --namespace NAME --output DIR
    def run_runtime(argv, out:, err:)
      options = { namespace: Q::DEFAULT_NAMESPACE }
      parser = OptionParser.new do |o|
        o.banner = "Usage: openapi-pascal runtime --output DIR [--namespace NAME]"
        o.on("--namespace NAME", "Unit name prefix of the copy (default OpenApi), e.g. Trackberry.Runtime") { |v| options[:namespace] = v }
        o.on("--output DIR", "Directory for the renamed runtime units") { |v| options[:output] = v }
        o.on("-h", "--help") { out.puts o; return 0 }
      end
      parser.parse!(argv)
      unless argv.empty?
        err.puts "openapi-pascal runtime: unexpected argument #{argv.first.inspect}"
        err.puts parser
        return 2
      end
      unless options[:output]
        err.puts "missing: --output"
        err.puts parser
        return 2
      end

      Runtime.copy(options[:namespace], options[:output]).each { |name| out.puts File.join(options[:output], name) }
      0
    rescue OptionParser::ParseError, Error => e
      err.puts "openapi-pascal: #{e.message}"
      1
    end
  end
end
