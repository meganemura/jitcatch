# frozen_string_literal: true

require_relative "../test_helper"

class TestChangesGraph < Minitest::Test
  CHAIN = <<~RUBY
    class Chain
      def a1
        a2
      end

      def a2
        a3
      end

      def a3
        a4
      end

      def a4
        a5
      end

      def a5
        a6
      end

      def a6
        BODY
      end

      def gone
        1
      end

      def user
        gone
      end
    end
  RUBY

  KIND = <<~RUBY
    class Kind
      def self.go
        1
      end

      def go
        2
      end

      def run
        go
      end
    end
  RUBY

  def test_call_graph_depth_callsite_cap_kinds_and_removed_callers
    with_repo do |repo|
      callers = (1..9).map { |n| "  def c#{n}\n    Hub.new.target\n  end\n" }.join("\n")
      repo.write("lib/chain.rb", CHAIN.sub("BODY", "6"))
      repo.write("lib/kind.rb", KIND)
      repo.write("lib/hub.rb", "class Hub\n  def target\n    1\n  end\nend\n\nclass Callers\n#{callers}end\n")
      repo.write("test/chain_test.rb", "Chain.new.a6\nHub.new.target\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/chain.rb", CHAIN.sub("BODY", "7").sub("  def gone\n    1\n  end\n\n", "").sub("    gone\n", "    0\n"))
      repo.write("lib/kind.rb", KIND.sub("    1\n", "    10\n").sub("    2\n", "    20\n"))
      repo.write("lib/hub.rb", "class Hub\n  def target\n    2\n  end\nend\n\nclass Callers\n#{callers}end\n")
      repo.commit("Change the leaves.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")
      by_name = doc["methods"].to_h { |method| [method["name"], method] }

      assert_equal %w[Chain#a2 Chain#a3 Chain#a4 Chain#a5], by_name.fetch("Chain#a6")["reachable_from"]
      assert_equal %w[Chain#a1 Chain#a2 Chain#a3 Chain#a4 Chain#a5], by_name.fetch("Chain#a6")["reached_by"], "the assessor's reach has no depth limit"
      assert_equal ["lib/chain.rb"], by_name.fetch("Chain#a6")["callsites"].map { |site| site["file"] }
      assert_equal ["removed", ["Chain#user"]], [by_name.fetch("Chain#gone")["change"], by_name["Chain#gone"]["callsites"].map { |site| site["enclosing"] }]
      assert_equal [["Kind#run"], []], [by_name.fetch("Kind#go")["callsites"].map { |site| site["enclosing"] }, by_name.fetch("Kind.go")["callsites"]]
      target = by_name.fetch("Hub#target")
      assert_equal [8, 1], [target["callsites"].size, target["callsites_omitted"]]
      assert_equal [8, 9], [target["reachable_from"].size, target["reached_by"].size], "the assessor's reach has no cap"
      assert_includes JitCatch::Render.context_text(doc), "(+1 more)"
    end
  end

  RECEIVERS = <<~RUBY
    module Ns
      class A
        def strip
          BODY
        end

        def self.build
          BODY
        end

        def again
          strip
        end

        def mine
          self.strip
        end

        def remake
          self.class.build
        end

        def on_a_result
          again.strip
        end

        def on_a_self_result
          self.again.build
        end

        def self.sample
          new.strip
        end
      end

      class B
        def text(line)
          line.strip
        end

        def fresh
          A.new.strip
        end

        def made
          A.build
        end

        def qualified
          Ns::A.build
        end

        def unknown_class
          File.build
        end

        def chained
          A.build.strip
        end
      end
    end

    class C
      include Helpers

      def run
        helper
      end
    end

    module Helpers
      def helper
        BODY
      end
    end
  RUBY

  def test_a_call_on_a_receiver_of_unknown_class_is_not_an_edge
    with_repo do |repo|
      repo.write("lib/ns.rb", RECEIVERS.gsub("BODY", "1"))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/ns.rb", RECEIVERS.gsub("BODY", "2"))
      repo.commit("Change the leaves.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")
      callers = doc["methods"].to_h { |method| [method["name"], method["callsites"].map { |site| site["enclosing"] }.sort] }

      assert_equal %w[Ns::A#again Ns::A#mine Ns::A.sample Ns::B#fresh], callers.fetch("Ns::A#strip")
      assert_equal %w[Ns::A#remake Ns::B#chained Ns::B#made Ns::B#qualified], callers.fetch("Ns::A.build")
      assert_equal %w[C#run], callers.fetch("Helpers#helper")
    end
  end

  def test_a_receiver_a_method_picks_from_constants_reaches_each_constant
    with_repo do |repo|
      leaf = "module Plain\n  def self.render(text) = text\nend\n\nmodule Fancy\n  def self.render(text) = BODY\nend\n"
      users = <<~SRC
        module Emit
          module_function

          def render(format, text)
            emitter_for(format).render(text)
          end

          def emitter_for(format)
            case format
            when "plain" then Plain
            when "fancy" then Fancy
            end
          end

          def looked_up(format, text)
            EMITTERS.fetch(format).render(text)
          end

          def mixed(format, text)
            either(format).render(text)
          end

          def either(format)
            format == "plain" ? Plain : format
          end

          def early(format, text)
            returned(format).render(text)
          end

          def returned(format)
            return Plain if format == "plain"

            Fancy
          end
        end
      SRC
      repo.write("lib/leaf.rb", leaf.sub("BODY", "text"))
      repo.write("lib/emit.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/leaf.rb", leaf.sub("BODY", "text.upcase"))
      repo.commit("Shout the fancy text.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["Fancy.render", ["Emit.render"]]], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
      assert_equal %w[Emit.early Emit.looked_up Emit.mixed], doc["methods"].fetch(0)["dynamic_callers"].map { |caller| caller["from"] }
    end
  end

  # The router calls a controller action; no code in the app sends its name.
  def test_a_controller_action_in_reachable_from_names_no_dynamic_caller
    with_repo do |repo|
      repo.write("lib/sync.rb", "class Sync\n  def self.call(id) = id\nend\n")
      repo.write("lib/things_controller.rb", "class ThingsController\n  def update = Sync.call(1)\nend\n")
      repo.write("lib/crypto.rb", <<~RUBY)
        class Crypto
          def encrypt(text)
            cipher = OpenSSL::Cipher.new("aes-256-cbc").encrypt
            cipher.update(text) + cipher.final
          end

          def sync(job) = job.call(2)
        end
      RUBY
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/sync.rb", "class Sync\n  def self.call(id) = id + 1\nend\n")
      repo.commit("Shift the id.", date: "2026-02-12T00:00:00Z")

      method = JitCatch::Changes.between(repo.dir, "base", "HEAD")["methods"].fetch(0)

      assert_equal ["ThingsController#update"], method["reachable_from"]
      assert_equal [{ "from" => "Crypto#sync", "name" => "call" }], method["dynamic_callers"]
    end
  end

  # `call` on a local that only ever holds a lambda, a proc, or the block
  # given runs that block, so it reaches no `self.call` of the repository.
  # A parameter, or a local that may hold something else, still may.
  def test_a_call_on_a_local_that_holds_only_a_block_names_no_dynamic_caller
    with_repo do |repo|
      repo.write("lib/sync.rb", "class Sync\n  def self.call(id) = id\nend\n")
      repo.write("lib/jobs.rb", <<~RUBY)
        class Jobs
          def given(&block) = block.call(1)
          def stabby = (step = ->(id) { id }; step.(1))
          def named = (step = lambda { |id| id }; step.call(1))
          def built = (step = Proc.new { |id| id }; step.call(1))
          def passed(job) = job.call(2)
          def either(job) = (step = job || proc { |id| id }; step.call(3))
        end
      RUBY
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/sync.rb", "class Sync\n  def self.call(id) = id + 1\nend\n")
      repo.commit("Shift the id.", date: "2026-02-12T00:00:00Z")

      method = JitCatch::Changes.between(repo.dir, "base", "HEAD")["methods"].fetch(0)

      assert_equal %w[Jobs#either Jobs#passed], method["dynamic_callers"].map { |caller| caller["from"] }
    end
  end

  def test_a_block_pass_of_a_symbol_calls_that_name
    with_repo do |repo|
      repo.write("lib/order.rb", "class Line\nend\n\nclass Order\n  def initialize(lines) = @lines = lines\n  def total_cents = @lines.sum(&:total_cents)\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/order.rb", "class Line\n  def total_cents = 1\nend\n\nclass Order\n  def initialize(lines) = @lines = lines\n  def total_cents = @lines.sum(&:total_cents)\nend\n")
      repo.commit("Price a line.", date: "2026-02-12T00:00:00Z")

      method = JitCatch::Changes.between(repo.dir, "base", "HEAD")["methods"].find { |item| item["name"] == "Line#total_cents" }

      assert_equal [{ "from" => "Order#total_cents", "name" => "total_cents" }], method["dynamic_callers"]
    end
  end

  def test_an_instance_variable_built_from_one_class_is_that_class
    with_repo do |repo|
      leaf = "class Repo\n  def read\n    BODY\n  end\nend\n\nclass Other\n  def read\n    0\n  end\nend\n"
      users = <<~SRC
        class Store
          def initialize(repo)
            @repo = repo.is_a?(Repo) ? repo : Repo.new(repo)
            @either = rand > 0.5 ? Repo.new : Other.new
            @tested = Other.new ? Repo.new : nil
            @given = repo
          end

          def load
            @repo.read
          end

          def mixed
            @either.read
          end

          def passed
            @given.read
          end

          def tested
            @tested.read
          end
        end
      SRC
      repo.write("lib/repo.rb", leaf.sub("BODY", "1"))
      repo.write("lib/store.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/repo.rb", leaf.sub("BODY", "2"))
      repo.commit("Change read.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["Repo#read", ["Store#load", "Store#tested"]]], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
    end
  end

  def test_a_local_variable_built_from_one_class_in_its_method_is_that_class
    with_repo do |repo|
      leaf = "class Repo\n  def read\n    BODY\n  end\nend\n\nclass Other\n  def read\n    0\n  end\nend\n"
      users = <<~SRC
        class Store
          def load
            repo = Repo.new
            repo.read
          end

          def mixed(flag)
            repo = flag ? Repo.new : Other.new
            repo.read
          end

          def reassigned(given)
            repo = Repo.new
            repo = given
            repo.read
          end

          def elsewhere
            repo.read
          end

          def repo = Other.new

          def in_a_block
            [1].map { found = Repo.new; found.read }
          end
        end
      SRC
      repo.write("lib/repo.rb", leaf.sub("BODY", "1"))
      repo.write("lib/store.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/repo.rb", leaf.sub("BODY", "2"))
      repo.commit("Change read.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["Repo#read", ["Store#in_a_block", "Store#load"]]], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
    end
  end

  # Rails names a record after its model, so a value the source does not
  # type goes to the model its name names: a parameter, a block parameter,
  # an instance variable set from one, and an association reader.
  def test_a_value_the_source_does_not_type_goes_to_the_model_its_name_names
    with_repo do |repo|
      borrower = "class Borrower < ApplicationRecord\n  def approved_cents = BODY\nend\n"
      loan = <<~SRC
        class Loan < ApplicationRecord
          belongs_to :borrower
          belongs_to :cosigner, class_name: "Borrower"
          belongs_to :owner, polymorphic: true

          def approve(officer)
            borrower.approved_cents
          end

          def cosigned = cosigner.approved_cents

          def owned = owner.approved_cents
        end
      SRC
      services = <<~SRC
        module Approvals
          class Gate
            def initialize(loan)
              @loan = loan
            end

            def check(officer) = @loan.approve(officer)
          end
        end

        class Desk
          def approve_each(loans) = loans.each { |loan| loan.approve(nil) }

          def through(record) = record.approve(nil)

          def mixed(flag)
            loan = flag ? Borrower.new : Loan.new
            loan.approve(nil)
          end
        end
      SRC
      repo.write("app/models/application_record.rb", "class ApplicationRecord < ActiveRecord::Base\nend\n")
      repo.write("app/models/borrower.rb", borrower.sub("BODY", "1"))
      repo.write("app/models/loan.rb", loan)
      repo.write("app/services/approvals.rb", services)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("app/models/borrower.rb", borrower.sub("BODY", "2"))
      repo.commit("Count other approvals.", date: "2026-02-12T00:00:00Z")

      method = JitCatch::Changes.between(repo.dir, "base", "HEAD")["methods"].fetch(0)

      assert_equal ["app/models/loan.rb:7 Loan#approve", "app/models/loan.rb:10 Loan#cosigned"], method["callsites"].map { |site| "#{site["file"]}:#{site["line"]} #{site["enclosing"]}" }
      assert_equal %w[Approvals::Gate#check Desk#approve_each Loan#approve Loan#cosigned], method["reachable_from"]
      assert_equal({ "Approvals::Gate#check" => 2, "Desk#approve_each" => 2, "Loan#approve" => 1, "Loan#cosigned" => 1 }, method["caller_depths"])
      assert_equal [%w[Desk#mixed approve], %w[Desk#through approve], %w[Loan#owned approved_cents]], method["dynamic_callers"].map { |caller| caller.values_at("from", "name") }
    end
  end

  def test_a_self_call_does_not_reach_another_class_method_or_past_an_attribute
    with_repo do |repo|
      leaf = "class Runner\n  def self.simulate\n    BODY\n  end\n\n  def label\n    BODY\n  end\n\n  def size\n    BODY\n  end\nend\n"
      users = <<~SRC
        class Mismatch
          attr_reader :label

          def to_s
            simulate
          end

          def name
            label
          end

          def count
            size
          end
        end
      SRC
      repo.write("lib/runner.rb", leaf.gsub("BODY", "1"))
      repo.write("lib/mismatch.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/runner.rb", leaf.gsub("BODY", "2"))
      repo.commit("Change the runner.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")
      callers = doc["methods"].to_h { |method| [method["name"], method["callsites"].map { |site| site["enclosing"] }] }

      assert_equal({ "Runner.simulate" => [], "Runner#label" => [], "Runner#size" => ["Mismatch#count"] }, callers)
    end
  end

  def test_parse_errors_and_oversized_files_are_not_indexed
    with_repo do |repo|
      big = "class Big\n  def size\n    1\n  end\nend\n#{"#" * 200_001}\n"
      repo.write("lib/big.rb", big)
      repo.write("lib/ok.rb", "class Ok\n  def n\n    1\n  end\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/big.rb", big.sub("    1\n", "    2\n"))
      repo.write("lib/ok.rb", "class Ok\n  def n\n    2\n  end\n")
      repo.commit("Break ok.rb.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["head", "lib/ok.rb"]], doc["parse_errors"].map { |err| err.values_at("ref", "file") }
      refute_empty doc["parse_errors"].fetch(0)["message"]
      assert_equal [["Ok#n", "removed"]], doc["methods"].map { |method| method.values_at("name", "change") }
    end
  end

  def test_a_symlinked_ruby_file_is_not_parsed_as_its_link_path
    with_repo do |repo|
      repo.write("lib/b/real_file.rb", "def x = 1\n")
      FileUtils.mkdir_p(File.join(repo.dir, "lib/a"))
      File.symlink("../b/real_file.rb", File.join(repo.dir, "lib/a/link_file.rb"))
      repo.write("lib/c.rb", "def y = 1\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/c.rb", "def y = 2\n")
      repo.commit("head", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_empty doc["parse_errors"]
      assert_equal [["#y", "lib/c.rb"]], doc["methods"].map { |method| method.values_at("name", "file") }
    end
  end

  def test_constants_test_files_and_the_grep_of_tests
    with_repo do |repo|
      shop = <<~RUBY
        class Shop
          LIMIT = 3
          RATE = 8
          OLD = 1

          def tax
            RATE
          end

          def price
            LIMIT + 1
          end

          def cap
            LIMIT
          end

          def id
            LIMIT
          end
        end
      RUBY
      repo.write("lib/shop.rb", shop)
      repo.write("lib/other.rb", "module Other\n  KEEP = 1\nend\n")
      repo.write("lib/notes.rb", "# price tax\n")
      repo.write("spec/shop_spec.rb", "Shop.new.price\nShop.new.tax\nShop.new.id\n")
      repo.write("price_test.rb", "price\n")
      repo.write("test/reader.rb", "def limit_reader\n  Shop::LIMIT\nend\n")
      repo.write("test/unrelated_test.rb", "nothing here\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/shop.rb", shop.sub("LIMIT = 3", "LIMIT = 4").sub("  OLD = 1\n", "  NEW = 2\n").sub("    LIMIT + 1\n", "    LIMIT + 2\n"))
      repo.write("test_price.rb", "Shop.new.price\n")
      repo.commit("Raise LIMIT.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")
      constants = doc["constants"].map { |const| const.values_at("name", "change") }
      methods = doc["methods"].to_h { |method| [method["name"], method] }

      assert_equal [["Shop::LIMIT", "modified"], ["Shop::NEW", "added"], ["Shop::OLD", "removed"]], constants.sort
      assert_equal [["Shop#cap", "affected"], ["Shop#id", "affected"], ["Shop#price", "modified"]],
        methods.values.map { |method| method.values_at("name", "change") }.sort
      assert_nil methods.fetch("Shop#price")["via_constant"]
      # Files that name Shop come before the bare grep hit.
      assert_equal %w[spec/shop_spec.rb test_price.rb price_test.rb], methods["Shop#price"]["existing_tests"].map { |hit| hit["file"] }
      assert_equal [], methods.fetch("Shop#id")["existing_tests"]
    end
  end

  def test_coverage_lines_bound_a_method_and_the_file_must_be_well_formed
    with_repo do |repo|
      repo.write("lib/calc.rb", "class Calc\n  def a\n    1\n  end\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/calc.rb", "class Calc\n  def a\n    2\n  end\n\n  def b\n    3\n  end\nend\n")
      repo.commit("Add b.", date: "2026-02-12T00:00:00Z")
      coverage = File.join(repo.dir, "coverage.json")
      write = ->(tests) { File.write(coverage, JSON.generate({ "format" => "jitcatch-coverage-v1", "tests" => tests })) }
      write.call([
        { "id" => "T#start", "file" => "t.rb", "lines" => { "lib/calc.rb" => [2] } },
        { "id" => "T#end", "file" => "t.rb", "lines" => { "lib/calc.rb" => [4] } },
        { "id" => "T#before", "file" => "t.rb", "lines" => { "lib/calc.rb" => [1] } },
        { "id" => "T#after", "file" => "t.rb", "lines" => { "lib/calc.rb" => [5, "2"] } },
        { "id" => "T#other", "file" => "t.rb", "lines" => { "lib/other.rb" => [2] } },
        { "id" => "T#flat", "file" => "t.rb", "lines" => { "lib/calc.rb" => 2 } },
        { "id" => "T#b", "file" => "u.rb", "lines" => { "lib/calc.rb" => [7] } }
      ])

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD", coverage: coverage)
      hits = doc["methods"].to_h { |method| [method["name"], method["existing_tests"].map { |hit| hit["test"] }] }
      assert_equal({ "Calc#a" => ["T#end", "T#start"], "Calc#b" => ["T#b"] }, hits)

      {
        nil => "coverage file not found: ",
        "{" => "coverage file is not JSON: ",
        JSON.generate({ "format" => "other", "tests" => [] }) => "coverage file must be JSON object",
        JSON.generate({ "format" => "jitcatch-coverage-v1" }) => "coverage file must be JSON object",
        JSON.generate({ "format" => "jitcatch-coverage-v1", "tests" => [1] }) => "coverage test entries must be objects"
      }.each do |body, message|
        body.nil? ? File.delete(coverage) : File.write(coverage, body)
        error = assert_raises(JitCatch::UsageError) { JitCatch::Changes.between(repo.dir, "base", "HEAD", coverage: coverage) }
        assert error.message.start_with?(message), error.message
      end
    end
  end

  def test_entrypoints_list_changed_methods_first_and_a_removed_class_from_base
    with_repo do |repo|
      repo.write("lib/keep.rb", "class Keep\n  def z\n    1\n  end\n\n  def a\n    1\n  end\n\n  private\n\n  def hidden\n    1\n  end\nend\n")
      repo.write("lib/drop.rb", "class Drop\n  def run\n    1\n  end\nend\n")
      repo.write("lib/top.rb", "def helper\n  1\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/keep.rb", "class Keep\n  def z\n    2\n  end\n\n  def a\n    1\n  end\n\n  private\n\n  def hidden\n    2\n  end\nend\n")
      FileUtils.rm(File.join(repo.dir, "lib/drop.rb"))
      repo.write("lib/top.rb", "def helper\n  2\nend\n")
      repo.commit("Change z, hidden, helper; drop Drop.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal({
        "Drop" => [["Drop#run", "removed"]],
        "Keep" => [["Keep#z", "modified"], ["Keep#a", "unchanged"]]
      }, doc["entrypoints"].to_h { |entry| [entry["class"], entry["methods"].map { |method| method.values_at("name", "role") }] })
    end
  end

  def test_entrypoints_leave_out_a_new_the_class_made_private
    with_repo do |repo|
      model = "class Model\n  private_class_method :new\n\n  def self.plain = new(1)\n\n  def initialize(n) = @n = n\n\n  def value = BODY\nend\n"
      single = "class Single\n  class << self\n    private :new\n  end\n\n  def initialize = nil\n\n  def run = BODY\nend\n"
      again = "class Again\n  private_class_method :new\n  public_class_method :new\n\n  def initialize = nil\n\n  def run = BODY\nend\n"
      other = "class Other\n  def self.helper = nil\n  private_class_method :helper\n\n  def new = nil\n  private :new\n\n  def initialize = nil\n\n  def run = BODY\nend\n"
      files = { "model" => model, "single" => single, "again" => again, "other" => other }
      files.each { |name, text| repo.write("lib/#{name}.rb", text.sub("BODY", "1")) }
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      files.each { |name, text| repo.write("lib/#{name}.rb", text.sub("BODY", "2")) }
      repo.commit("Change each body.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal({
        "Again" => [["Again#run", "modified"], ["Again.new", "unchanged"]],
        "Model" => [["Model#value", "modified"], ["Model.plain", "unchanged"]],
        "Other" => [["Other#run", "modified"], ["Other.new", "unchanged"]],
        "Single" => [["Single#run", "modified"]]
      }, doc["entrypoints"].to_h { |entry| [entry["class"], entry["methods"].map { |method| method.values_at("name", "role") }] })
    end
  end

  def test_the_entrypoint_cap_keeps_the_callers_of_a_changed_method
    with_repo do |repo|
      source = ["module Support", *("a".."n").map { |name| "  def self.#{name} = 0" }, "  def self.outcomes = text(1)", "  def self.text(n) = BODY", "  private_class_method :text", "end", ""].join("\n")
      repo.write("lib/support.rb", source.sub("BODY", "n.to_s"))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/support.rb", source.sub("BODY", "n.to_s * 2"))
      repo.commit("Say it twice.", date: "2026-02-12T00:00:00Z")

      entry = JitCatch::Changes.between(repo.dir, "base", "HEAD")["entrypoints"].fetch(0)

      assert_equal [["Support.outcomes", "Support.a"], 3], [entry["methods"].first(2).map { |method| method["name"] }, entry["omitted"]]
      assert_includes JitCatch::Render.context_text(JitCatch::Changes.between(repo.dir, "base", "HEAD")), "entrypoints Support:\n  Support.outcomes unchanged\n"
      assert_includes JitCatch::Render.context_text(JitCatch::Changes.between(repo.dir, "base", "HEAD")), "  Support.k unchanged\n  (+3 more)\n"
    end
  end

  def test_a_call_of_new_reaches_initialize_and_what_initialize_calls
    with_repo do |repo|
      runner = "class Runner\n  def initialize = boot\n\n  def self.fresh = new\n\n  private def boot = BODY\nend\n\nclass Quiet < Runner\nend\n"
      users = <<~SRC
        class Engine
          def self.explore = Runner.new
          def self.hush = Quiet.new
        end
      SRC
      repo.write("lib/runner.rb", runner.sub("BODY", "1"))
      repo.write("lib/engine.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/runner.rb", runner.sub("BODY", "2"))
      repo.commit("Boot to 2.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["Runner#boot", ["Engine.explore", "Engine.hush", "Runner#initialize", "Runner.fresh"]]], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
    end
  end

  # `new` and the `initialize` it runs are one call written once, so the
  # hop into `initialize` does not use up the depth `reachable_from` keeps.
  def test_the_hop_from_new_into_initialize_costs_no_depth
    with_repo do |repo|
      runner = "class Runner\n  def initialize = boot\n\n  private def boot = BODY\nend\n"
      users = "module Cli\n  def self.a1 = a2\n  def self.a2 = a3\n  def self.a3 = a4\n  def self.a4 = Runner.new\n  def self.a5 = a1\nend\n"
      repo.write("lib/runner.rb", runner.sub("BODY", "1"))
      repo.write("lib/cli.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/runner.rb", runner.sub("BODY", "2"))
      repo.commit("Boot to 2.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["Runner#boot", ["Cli.a1", "Cli.a2", "Cli.a3", "Cli.a4", "Runner#initialize"]]], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
    end
  end

  # A superclass is looked up from the namespace around its class header.
  # Ruby reads it before it defines the class, so `Error` in
  # `class Error < Error` inside `Shop` is the outer `Error`, not itself.
  def test_a_superclass_is_looked_up_from_outside_the_class_it_heads
    with_repo do |repo|
      errors = "class Error < StandardError\n  def initialize(message = nil)\n    super(BODY)\n  end\nend\n"
      shop = <<~SRC
        module Shop
          class Error < Error
          end

          class Record
            def initialize = @at = BODY
          end

          class Order < Record
          end

          def self.refuse = Error.new
          def self.take = Order.new
        end
      SRC
      repo.write("lib/error.rb", errors.sub("BODY", "message"))
      repo.write("lib/shop.rb", shop.sub("BODY", "1"))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/error.rb", errors.sub("BODY", "message.to_s"))
      repo.write("lib/shop.rb", shop.sub("BODY", "2"))
      repo.commit("Say the message as text.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [["Error#initialize", ["Shop.refuse"]], ["Shop::Record#initialize", ["Shop.take"]]], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
    end
  end

  # ActiveRecord's `create`, `create!`, and `build` call `new`, so on a
  # model they reach `initialize`. On any other class they are methods the
  # index does not see, and reach nothing. A class method of that name
  # takes the call, and an instance has no `build` of its own.
  def test_create_and_build_reach_initialize_only_on_an_active_record_model
    with_repo do |repo|
      models = <<~SRC
        class ApplicationRecord < ActiveRecord::Base
        end

        class Post < ApplicationRecord
          def initialize(attributes = nil)
            super
            BODY
          end
        end

        class Report
          def initialize
            BODY
          end
        end

        class Journal < ApplicationRecord
          def self.create(text) = text
        end

        class Note < Journal
          def initialize
            BODY
          end
        end
      SRC
      users = <<~SRC
        class Feed
          def publish = Post.create(title: "a")
          def publish! = Post.create!(title: "a")
          def draft = Post.build
          def report = Report.build
          def saved = Report.create
          def jotted = Note.create("a")
          def again = @post.build

          def initialize
            @post = Post.new
          end
        end
      SRC
      repo.write("app/models.rb", models.gsub("BODY", "1"))
      repo.write("app/feed.rb", users)
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("app/models.rb", models.gsub("BODY", "2"))
      repo.commit("Start at 2.", date: "2026-02-12T00:00:00Z")

      doc = JitCatch::Changes.between(repo.dir, "base", "HEAD")

      assert_equal [
        ["Note#initialize", []],
        ["Post#initialize", ["Feed#draft", "Feed#initialize", "Feed#publish", "Feed#publish!"]],
        ["Report#initialize", []]
      ], doc["methods"].map { |method| method.values_at("name", "reachable_from") }
    end
  end

  # `send(:helper)` with a literal name calls `helper` on the receiver of
  # `send`, so it is an edge like a plain call.
  def test_a_send_with_a_literal_name_is_an_edge
    with_repo do |repo|
      sender = ->(value) { "class Sender\n  def go = send(:helper)\n\n  def other = public_send(\"helper\")\n\n  def unread = send(name)\n\n  private\n\n  def helper = #{value}\nend\n" }
      repo.write("lib/sender.rb", sender.call(1))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/sender.rb", sender.call(2))
      repo.commit("Help by two.", date: "2026-02-12T00:00:00Z")

      helper = JitCatch::Changes.between(repo.dir, "base", "HEAD")["methods"].fetch(0)

      assert_equal %w[Sender#go Sender#other], helper["reachable_from"]
    end
  end
end
