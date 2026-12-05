# frozen_string_literal: true

require "erb"

module OpenApiPascal
  # Renders ERB templates from generator/templates. The template sees the
  # context object as self and the given locals.
  module Templates
    DIR = File.expand_path("../../templates", __dir__)

    module_function

    def render(name, context, locals = {})
      path = File.join(DIR, "#{name}.erb")
      erb = ERB.new(File.read(path, encoding: "UTF-8"), trim_mode: "-")
      erb.filename = path
      b = context.instance_eval { binding }
      locals.each { |key, value| b.local_variable_set(key, value) }
      erb.result(b)
    end
  end
end
