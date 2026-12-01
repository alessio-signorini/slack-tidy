# frozen_string_literal: true

module SlackTidy
  module LLM
    # A small hand-written schema check, enough for the profile and judge outputs.
    #   {type: :object, required: [...], properties: {name: schema}}
    #   {type: :array, items: schema, max_items: 10}
    #   {type: :string, enum: [...], max_length: 100}, :number (min/max), :boolean; nullable: true
    module Schema
      module_function

      # Returns an array of error strings. Empty means valid.
      def validate(value, schema, path = "$")
        return [] if value.nil? && schema[:nullable]

        case schema[:type]
        when :object then object_errors(value, schema, path)
        when :array then array_errors(value, schema, path)
        when :string then string_errors(value, schema, path)
        when :number then number_errors(value, schema, path)
        when :boolean then [true, false].include?(value) ? [] : ["#{path} must be a boolean"]
        else ["#{path}: unknown schema type #{schema[:type].inspect}"]
        end
      end

      def object_errors(value, schema, path)
        return ["#{path} must be an object"] unless value.is_a?(Hash)

        errors = Array(schema[:required]).reject { |k| value.key?(k.to_s) }.map { |k| "#{path}.#{k} is required" }
        (schema[:properties] || {}).each do |key, sub|
          errors.concat(validate(value[key.to_s], sub, "#{path}.#{key}")) if value.key?(key.to_s)
        end
        errors
      end

      def array_errors(value, schema, path)
        return ["#{path} must be an array"] unless value.is_a?(Array)

        errors = []
        errors << "#{path} has more than #{schema[:max_items]} items" if schema[:max_items] && value.size > schema[:max_items]
        value.each_with_index { |item, i| errors.concat(validate(item, schema[:items], "#{path}[#{i}]")) } if schema[:items]
        errors
      end

      def string_errors(value, schema, path)
        return ["#{path} must be a string"] unless value.is_a?(String)
        return ["#{path} must be one of #{schema[:enum].join(', ')}"] if schema[:enum] && !schema[:enum].include?(value)
        return ["#{path} is longer than #{schema[:max_length]} characters"] if schema[:max_length] && value.length > schema[:max_length]

        []
      end

      def number_errors(value, schema, path)
        return ["#{path} must be a number"] unless value.is_a?(Numeric)
        return ["#{path} must be >= #{schema[:min]}"] if schema[:min] && value < schema[:min]
        return ["#{path} must be <= #{schema[:max]}"] if schema[:max] && value > schema[:max]

        []
      end
    end
  end
end
