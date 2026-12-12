# frozen_string_literal: true

require_relative "property_helper"
require "rbs"

# rbs-inline can miss a private declaration that names earlier definitions.
# Check both sides of the boundary, including the public rules that follow.
class TestSignatureVisibility < Minitest::Test
  def test_readers_visibility_matches_the_shipped_signatures
    loader = RBS::EnvironmentLoader.new
    loader.add(library: "prism")
    loader.add(path: Pathname(__dir__).parent.parent + "sig")
    env = RBS::Environment.from_loader(loader).resolve_type_names
    builder = RBS::DefinitionBuilder.new(env: env)
    methods = builder.build_instance(RBS::TypeName.parse("::JitCatch::Readers")).methods
    readers = JitCatch::Readers
    readers.public_instance_methods(false).each do |name|
      assert_equal :public, methods.fetch(name).accessibility, name.to_s
    end
    readers.private_instance_methods(false).each do |name|
      assert_equal :private, methods.fetch(name).accessibility, name.to_s
    end
  end
end
