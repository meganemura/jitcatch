# frozen_string_literal: true

require_relative "../test_helper"

class TestCoverageFile < Minitest::Test
  def test_loading_a_definition_does_not_count_as_calling_it
    with_repo do |repo|
      box = <<~RUBY
        class Box
          def price
            10
          end
          def self.total = 10
          def unused = 10
        end
      RUBY
      repo.write("lib/box.rb", box)
      repo.commit("Initial prices", date: "2026-02-11T00:00:00Z")
      repo.write("lib/box.rb", box.gsub("10", "20"))
      repo.commit("Raise prices", date: "2026-02-12T00:00:00Z")

      # Coverage belongs to the process. Keep the suite's counters intact.
      script = <<~'CODE'
        require "coverage"
        require "jitcatch"
        Coverage.start(lines: true, methods: true)
        require_relative "lib/box"
        def record(id)
          lines = JitCatch::CoverageFile.method_lines(Coverage.result(stop: false, clear: true))
          { id: id, file: "test/box_test.rb", lines: lines }
        end
        tests = [record("load")]
        2.times { Box.new.price }
        tests << record("price")
        Box.total
        tests << record("total")
        File.write("hits.json", JSON.generate(format: "jitcatch-coverage-v1", tests: tests))
      CODE
      lib = File.expand_path("../../lib", __dir__)
      output, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script, chdir: repo.dir)
      assert status.success?, output

      path = File.join(repo.dir, "hits.json")
      rows = JSON.parse(File.read(path)).fetch("tests")
      assert_equal [{}, { "lib/box.rb" => [2] }, { "lib/box.rb" => [5] }], rows.map { |row| row.fetch("lines") }
      doc = JitCatch::Changes.between(repo.dir, "HEAD~", "HEAD", coverage: path)
      hits = doc["methods"].to_h do |method|
        [method["name"], method["existing_tests"].map { |test| test["test"] }]
      end
      assert_equal({ "Box#price" => ["price"], "Box.total" => ["total"], "Box#unused" => [] }, hits)
    end
  end

  def test_an_entry_point_without_a_class_and_an_empty_coverage_file
    with_repo do |repo|
      totals = "def total\n  fee\nend\ndef fee\n  1\nend\n"
      repo.write("lib/totals.rb", totals)
      repo.write("test/totals_test.rb", "self.total\n")
      repo.commit("Base", date: "2026-02-11T00:00:00Z")
      repo.write("lib/totals.rb", totals.sub("1", "2"))
      repo.commit("Raise the fee", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "HEAD~", "HEAD")
      fee = doc["methods"].fetch(0)
      assert_equal "#fee", fee["name"]
      assert_equal [{ "file" => "test/totals_test.rb", "entry_points" => ["#total"] }], fee["entry_point_tests"]

      path = File.join(repo.dir, "coverage.json")
      File.write(path, JSON.generate(format: "jitcatch-coverage-v1", tests: []))
      covered = JitCatch::Changes.between(repo.dir, "HEAD~", "HEAD", coverage: path)
      assert_empty covered["methods"].fetch(0)["entry_point_tests"]
    end
  end

  def test_only_files_under_the_root_contribute_sorted_unique_method_lines
    root = File.expand_path("shop")
    counts = { [String, :b, 8, 0, 9, 3] => 1, [String, :a, 2, 0, 4, 3] => 1, [String, :c, 8, 5, 8, 12] => 1 }
    result = { "#{root}/box.rb" => { methods: counts }, "#{root}-old/box.rb" => { methods: counts } }
    assert_equal({ "box.rb" => [2, 8] }, JitCatch::CoverageFile.method_lines(result, root: root))
  end
end
