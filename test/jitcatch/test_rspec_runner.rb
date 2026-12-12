# frozen_string_literal: true

require_relative "../test_helper"

# These run the real rspec-core. It is not a dependency of jitcatch, so on a
# Ruby without it installed they skip.
class TestRSpecRunner < Minitest::Test
  BASE_CART = <<~RUBY
    class Cart
      def initialize(prices)
        @prices = prices
      end

      def total
        @prices.sum
      end

      def label
        "cart"
      end

      def discount(rate)
        total * rate
      end

      def count
        @prices.size
      end
    end
  RUBY

  HEAD_CART = <<~RUBY
    class Cart
      def initialize(prices)
        @prices = prices
      end

      def total
        @prices.sum + 1
      end

      def label
        "cart"
      end

      def discount(rate, cap)
        [total * rate, cap].min
      end
    end
  RUBY

  SPEC_HELPER = <<~RUBY
    require "cart"

    RSpec.configure do |config|
      config.order = :random
    end
  RUBY

  RAILS_HELPER = <<~RUBY
    require "spec_helper"
    require File.expand_path("../config/environment", __dir__)
  RUBY

  # CI sets JITCATCH_RSPEC=required, so a bundle that lost rspec-core fails
  # the job instead of skipping these.
  def setup
    return unless Gem::Specification.find_all_by_name("rspec-core").empty?

    flunk "rspec-core is not installed for #{RUBY_VERSION}" if ENV["JITCATCH_RSPEC"] == "required"
    skip "rspec-core is not installed for #{RUBY_VERSION}"
  end

  def rails_shaped(repo, cart)
    repo.write("lib/cart.rb", cart)
    repo.write("config/environment.rb", "APP_ENV = \"test\"\n")
    repo.write(".rspec", "--require spec_helper\n--format documentation\n")
    repo.write("spec/spec_helper.rb", SPEC_HELPER)
    repo.write("spec/rails_helper.rb", RAILS_HELPER)
  end

  def cart_history(repo)
    rails_shaped(repo, BASE_CART)
    repo.commit("base", date: "2026-02-11T00:00:00Z")
    repo.branch("base")
    rails_shaped(repo, HEAD_CART)
    repo.commit("Add one to the total, cap the discount, drop count.", date: "2026-02-12T00:00:00Z")
  end

  def test_a_rails_helper_that_cannot_boot_on_either_side_stops_the_run
    with_repo do |repo|
      cart_history(repo)
      boot = "module ActiveRecord\n  class NoDatabaseError < StandardError; end\nend\nraise ActiveRecord::NoDatabaseError, \"We could not find your database: app_test2.\"\n"
      repo.write("config/environment.rb", boot)
      repo.commit("Need a database.", date: "2026-02-13T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "cart_spec.rb" => %(require "rails_helper"\n\nRSpec.describe(Cart) { it("sums") { expect(Cart.new([1]).total).to eq(1) } }\n) })

      err = assert_raises(JitCatch::EnvironmentError) { JitCatch::Runner.run(repo.dir, "HEAD", "HEAD", tests, reruns: 0) }

      assert_equal "load", err.doc["stage"]
      assert_equal [["ActiveRecord::NoDatabaseError: We could not find your database: app_test2."]] * 2, err.doc["setup_failed"].map { |failure| failure["stderr"].first(1) }
    end
  end

  def test_classifies_each_example_of_a_spec_that_requires_rails_helper
    with_repo do |repo|
      cart_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "cart_spec.rb" => <<~RUBY,
          require "rails_helper"

          RSpec.describe Cart do
            subject(:cart) { described_class.new(prices) }

            let(:prices) { [1, 2] }

            describe "#total" do
              before { prices << 3 }

              it "sums the prices" do
                expect(cart.total).to eq(6)
              end
            end

            describe "#label" do
              it "names the cart" do
                expect(cart.label).to eq("cart")
              end
            end

            it "counts the prices" do
              expect(cart.count).to eq(2)
            end

            it "takes one rate" do
              expect { cart.discount(1) }.not_to raise_error
            end

            it "knows the app" do
              expect(APP_ENV).to eq("prod")
            end
          end
        RUBY
        "broken_spec.rb" => <<~RUBY
          require "rails_helper"
          require "cart_missing" if Cart.instance_method(:discount).arity == 2

          RSpec.describe Cart do
            it("builds") { expect(Cart.new([]).label).to eq("cart") }
          end
        RUBY
      })

      doc = without_installed_launcher { execute(repo, tests) }

      rows = doc["tests"].to_h { |test| [test["name"], test.values_at("disposition", "line", "tags", "mentions")] }
      assert_equal({
        "broken_spec.rb#load" => ["discarded", nil, ["discard:load_error", "error:LoadError", "touches:changed_method"], %w[Cart#label Cart.new discount label]],
        "Cart#label names the cart" => ["no_signal", 17, [], %w[Cart#label Cart.new label]],
        "Cart#total sums the prices" => ["reported", 11, %w[assertion report touches:changed_method], %w[Cart#total Cart.new total]],
        "Cart counts the prices" => ["discarded", 22, ["discard:signature_change", "error:NoMethodError", "touches:changed_method"], %w[Cart#count Cart.new count]],
        "Cart knows the app" => ["fail_on_base", 30, [], %w[Cart.new]],
        "Cart takes one rate" => ["discarded", 26, ["assertion", "discard:signature_change", "touches:changed_method"], %w[Cart#discount Cart.new discount]]
      }, rows, doc["tests"].map { |test| [test["name"], test["head"]["message"]] }.inspect)

      total = doc["tests"].find { |test| test["name"] == "Cart#total sums the prices" }
      assert_equal "expected: 6", total["head"]["message_first_line"]
      # The fixture has spec/, where RSpec finds its root without the pin.
      assert_equal JitCatch::Framework::RSpec.rerun("candidates/cart_spec.rb", nil, 11, pin_root: false), total["rerun"]
      assert_equal JitCatch::Framework::RSpec.rerun("candidates/broken_spec.rb", nil, nil, pin_root: false), doc["tests"].find { |test| test["name"] == "broken_spec.rb#load" }["rerun"]
      words = Shellwords.split(total["rerun"])
      stdout, status = Open3.capture2e(*words, chdir: repo.dir)
      refute status.success?, stdout
      assert_includes stdout, "got: 7"

      text = JitCatch::Render.run_text(doc)
      assert_includes text, "reported Cart#total sums the prices cart_spec.rb:11 #{total["method_id"]}\n"
      assert_includes text, "    expected: 6\n    got: 7\n    rerun: #{total["rerun"]}\n"
    end
  end

  def test_a_removed_method_that_unchanged_code_still_calls_is_reported
    with_repo do |repo|
      inherited_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "b_spec.rb" => <<~RUBY
          require "b"

          RSpec.describe B do
            it("m doubles") { expect(B.new.m(2)).to eq(4) }
            it("m rejects nil") { expect { B.new.m(nil) }.to raise_error(ArgumentError) }
            it("k triples") { expect(B.new.k(2)).to eq(6) }
            it("helper doubles") { expect(A.new.send(:helper, 2)).to eq(4) }
            it("helper rejects nil") { expect { A.new.send(:helper, nil) }.to raise_error(ArgumentError) }
            it("scale multiplies") { expect(A.new.send(:scale, 2, 3)).to eq(6) }
          end
        RUBY
      })

      doc = execute(repo, tests)

      rows = doc["tests"].to_h { |test| [test["name"].delete_prefix("B "), [test["disposition"], test["tags"].first(2)]] }
      assert_equal({
        "m doubles" => ["reported", ["caller:unchanged:lib/b.rb:5", "error:NoMethodError"]],
        "m rejects nil" => ["reported", ["assertion", "caller:unchanged:lib/b.rb:5"]],
        "k triples" => ["reported", ["caller:unchanged:lib/b.rb:9", "error:ArgumentError"]],
        "helper doubles" => ["discarded", ["discard:signature_change", "error:NoMethodError"]],
        "helper rejects nil" => ["discarded", ["assertion", "discard:signature_change"]],
        "scale multiplies" => ["discarded", ["discard:signature_change", "error:ArgumentError"]]
      }, rows)
    end
  end

  # RSpec puts lib/ of the nearest directory that holds spec/ first on the
  # load path, so a repository under a Rails app's tmp/ would load the app's
  # lib/ in the run's worktrees and in the rerun line.
  def test_the_run_and_its_rerun_load_the_repository_s_lib_under_another_project
    Dir.mktmpdir("jitcatch-outer-") do |outer|
      FileUtils.mkdir_p(File.join(outer, "spec"))
      FileUtils.mkdir_p(File.join(outer, "lib"))
      File.write(File.join(outer, "lib", "price.rb"), "module Price\n  def self.cents = 100\nend\n")
      repo = Support::Repo.new(File.join(outer, "tmp", "repo"))
      repo.write("lib/price.rb", "module Price\n  def self.cents = 100\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/price.rb", "module Price\n  def self.cents = 101\nend\n")
      repo.commit("Add a cent.", date: "2026-02-12T00:00:00Z")
      tests = File.join(outer, "candidates")
      write_tests(tests, {
        "price_spec.rb" => %(require "price"\n\nRSpec.describe(Price) { it("costs a dollar") { expect(Price.cents).to eq(100) } }\n)
      })

      doc = with_env("TMPDIR" => File.join(outer, "tmp")) { execute(repo, tests) }

      row = doc["tests"].fetch(0)
      assert_equal "reported", row["disposition"], row["head"]["message"]
      words = Shellwords.split(row["rerun"])
      stdout, status = Open3.capture2e(*words, chdir: repo.dir)
      refute status.success?, stdout
      assert_includes stdout, "got: 101"
    end
  end

  def test_a_flaky_example_is_dropped_and_its_neighbors_are_not_rerun_as_flaky
    with_repo do |repo|
      cart_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "flip_spec.rb" => <<~RUBY
          require "spec_helper"

          RSpec.describe Cart do
            it "is stable" do
              expect(Cart.new([1]).total).to eq(1)
            end

            it "flips" do
              runs = File.exist?("count") ? File.read("count").to_i : 0
              File.write("count", (runs + 1).to_s)
              expect(Cart.new([1]).total + runs).to eq(1)
            end
          end
        RUBY
      })

      doc = execute(repo, tests, reruns: 2)

      assert_equal({ "Cart flips" => "flaky", "Cart is stable" => "reported" }, doc["tests"].to_h { |test| [test["name"], test["disposition"]] })
    end
  end

  def test_a_bundle_with_rspec_and_no_minitest_runs_spec_candidates
    with_repo do |repo|
      repo.write("Gemfile", %(source "https://rubygems.org"\ngem "rspec-core"\ngem "rspec-expectations"\n))
      repo.write("lib/flag.rb", "module Flag\n  ON = true\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/flag.rb", "module Flag\n  ON = false\nend\n")
      repo.commit("Turn the flag off.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "flag_spec.rb" => %(require "flag"\n\nRSpec.describe Flag do\n  it("is on") { expect(Flag::ON).to be(true) }\nend\n)
      })

      doc = execute(repo, tests)

      assert_equal({ "base" => "ok", "head" => "ok" }, doc["bundle"])
      row = doc["tests"].fetch(0)
      assert_equal ["Flag is on", "reported", "bundle exec #{JitCatch::Framework::RSpec.rerun("candidates/flag_spec.rb", nil, 4)}"], row.values_at("name", "disposition", "rerun"), row["head"]["message"]
    end
  end

  def test_a_bundle_without_rspec_says_so
    with_repo do |repo|
      repo.write("Gemfile", %(source "https://rubygems.org"\ngem "minitest"\n))
      repo.write("lib/flag.rb", "module Flag; end\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/flag.rb", "module Flag\nend\n")
      repo.commit("Reformat.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "flag_spec.rb" => %(require "flag"\nRSpec.describe(Flag) { it("loads") { expect(Flag).to be_a(Module) } }\n) })

      failures = without_bundler_settings { setup_failures(repo, tests) }

      missing = [['rspec-core is not in the bundle: add gem "rspec" to the Gemfile'], []]
      assert_equal({ "base" => missing, "head" => missing }, failures)
    end
  end

  def test_a_raise_error_row_keeps_the_whole_message_that_came
    with_repo do |repo|
      repo.write("lib/a.rb", %(module A; def self.f = raise(KeyError, "k"); end\n))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/a.rb", %(module A; def self.f = raise(ArgumentError, "#{"x" * 200} wrapped k"); end\n))
      repo.commit("Wrap the key error.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "a_spec.rb" => %(require "a"\n\nRSpec.describe A do\n  it("raises a key error") { expect { A.f }.to raise_error(KeyError) }\nend\n) })

      row = execute(repo, tests)["tests"].fetch(0)

      assert_equal "expected KeyError, got #<ArgumentError: #{"x" * 200} wrapped k>", row["head"]["message"]
      rerun = Shellwords.split(row["rerun"])
      out, _status = Open3.capture2e(*rerun, chdir: repo.dir)
      assert_includes out, "#{"x" * 200} wrapped k>"
    end
  end

  # RUBYLIB stands in for a bundle that holds jitcatch: either way head's
  # Ruby loads jitcatch/rspec, and so does the reader's shell.
  def test_a_head_that_loads_the_launcher_reruns_with_plain_rspec_and_the_whole_message
    with_repo do |repo|
      repo.write("spec/.keep", "")
      repo.write("lib/a.rb", %(module A; def self.f = raise(KeyError, "k"); end\n))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/a.rb", %(module A; def self.f = raise(ArgumentError, "#{"x" * 200} wrapped k"); end\n))
      repo.commit("Wrap the key error.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "a_spec.rb" => %(require "a"\n\nRSpec.describe A do\n  it("raises a key error") { expect { A.f }.to raise_error(KeyError) }\nend\n) })
      lib = File.expand_path("../../lib", __dir__)

      run = ->(env) { with_env("RUBYLIB" => lib) { JitCatch::Assessor.apply(JitCatch::Runner.run(repo.dir, "base", "HEAD", tests, reruns: 0, timeout: 20, env: env)) }["tests"].fetch(0) }
      # The launcher is tried with the variables a candidate gets, so one
      # that --env does not pass cannot make the line plain rspec.
      assert_equal JitCatch::Framework::RSpec.rerun("candidates/a_spec.rb", nil, 4, pin_root: false), without_installed_launcher { run.call([]) }["rerun"]
      row = run.call(["RUBYLIB"])

      assert_equal "reported", row["disposition"], row["head"]["message"]
      assert_equal "rspec -I. -r jitcatch/rspec candidates/a_spec.rb:4", row["rerun"]
      shell = { "RUBYLIB" => lib, "PATH" => [Gem.bindir, ENV.fetch("PATH")].join(File::PATH_SEPARATOR) }
      out, status = Open3.capture2e(shell, "bash", "-c", row["rerun"], chdir: repo.dir)
      refute status.success?, out
      assert_includes out, "#{"x" * 200} wrapped k>"
    end
  end

  def test_a_script_an_example_starts_lends_its_calls_to_the_mentions
    with_repo do |repo|
      tool = "module Tool\n  def self.run = value + 1\n\n  def self.value = 0\nend\n"
      repo.write("lib/tool.rb", tool)
      repo.write("exe/tool", "require \"tool\"\nputs Tool.run\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/tool.rb", tool.sub("value = 0", "value = 1"))
      repo.commit("Start at one.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "tool_spec.rb" => %(RSpec.describe "tool" do\n  it("prints one") { expect(IO.popen(["ruby", "-Ilib", "exe/tool"], &:read)).to eq("1\\n") }\nend\n) })

      row = execute(repo, tests)["tests"].fetch(0)

      assert_equal ["m01", %w[assertion report touches:unchanged_caller]], row.values_at("method_id", "tags")
    end
  end

  def test_an_error_row_names_the_error_it_was_raised_from
    with_repo do |repo|
      repo.write("lib/a.rb", "module A; def self.g = 1; end\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/a.rb", %(module A; def self.g = (raise KeyError, "inner k" rescue raise ArgumentError, "outer"); end\n))
      repo.commit("Wrap a key error.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "a_spec.rb" => %(require "a"\n\nRSpec.describe A do\n  it("gets one") { expect(A.g).to eq(1) }\nend\n) })

      doc = execute(repo, tests)

      # Ruby 3.3 adds a `rescue in` frame on the same line as the error's own.
      assert_equal({ "file" => "candidates/a_spec.rb", "line" => 4 }, doc["tests"].fetch(0)["head"]["backtrace"].last)
      assert_includes JitCatch::Render.run_text(doc), "    outer\n    cause: KeyError: inner k\n    rerun: "
    end
  end

  def test_a_message_and_its_cause_name_the_tests_directory_where_they_named_the_copy
    with_repo do |repo|
      repo.write("lib/a.rb", "module A; def self.g = 1; end\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/a.rb", "module A; def self.g = 2; end\n")
      repo.commit("Give two.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      read = %(begin; File.read(File.join(__dir__, "none.json")); rescue SystemCallError; raise ArgumentError, "no \#{__dir__}"; end)
      write_tests(tests, { "a_spec.rb" => %(require "a"\n\nRSpec.describe A do\n  it("reads") { #{read} unless A.g == 1 }\nend\n) })

      head = execute(repo, tests)["tests"].fetch(0)["head"]

      assert_equal ["no {worktree}/candidates", "{worktree}/candidates/none.json"], [head["message"], head.dig("cause", "message")[/\S+\z/]]
    end
  end

  # The example's group or its receiver names the class whose `parse` it calls.
  def test_the_described_class_picks_the_related_method_among_same_named_ones
    with_repo do |repo|
      same_named_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "index_spec.rb" => %(require "a"\n\nRSpec.describe Index do\n  let(:result) { described_class.parse("x") }\n\n  it("keeps the text") { expect(result).to eq("x") }\nend\n),
        "log_spec.rb" => %(require "a"\n\nRSpec.describe "a log" do\n  it("keeps the text") { expect(Log.parse("x")).to eq("x") }\nend\n)
      })

      doc = execute(repo, tests)
      ids = doc["methods"].to_h { |method| [method["name"], method["id"]] }
      rows = doc["tests"].to_h { |test| [test["file"], test.values_at("method_id", "method_ids")] }

      assert_equal [ids.fetch("Index.parse"), [ids.fetch("Index.parse")]], rows.fetch("index_spec.rb")
      assert_equal [ids.fetch("Log.parse"), [ids.fetch("Log.parse")]], rows.fetch("log_spec.rb")
    end
  end

  # The example's name ends in "#load", as a file-level row's does.
  def test_an_example_named_like_a_load_row_that_errors_on_both_sides_is_a_row
    with_repo do |repo|
      cart_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "cart_spec.rb" => %(require "rails_helper"\n\nRSpec.describe(Cart) { it("#load") { raise ArgumentError, "no file" } }\n) })

      row = execute(repo, tests)["tests"].fetch(0)

      assert_equal ["Cart #load", "error", "error"], [row["name"], row["base"]["status"], row["head"]["status"]]
    end
  end

  def test_a_record_builder_and_a_factory_mention_the_constructor
    with_repo do |repo|
      record_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "record_standins.rb" => RECORD_STANDINS,
        "loan_spec.rb" => <<~RUBY
          require_relative "record_standins"
          require "loan"

          RSpec.describe Loan do
            include Factories

            it("creates") { expect(Loan.create!.approved_by).to eq("nobody") }
            it("builds a factory") { expect(create(:loan).approved_by).to eq("nobody") }
          end
        RUBY
      })

      doc = execute(repo, tests)

      id = doc["methods"].find { |method| method["name"] == "Loan#initialize" }["id"]
      rows = doc["tests"].to_h { |test| [test["name"], test.values_at("mentions", "method_id")] }
      assert_equal({ "Loan creates" => [%w[Loan.create! approved_by], id], "Loan builds a factory" => [%w[approved_by create(:loan)], id] }, rows)
      doc["tests"].each { |test| assert_includes test["tags"], "touches:changed_method", test["name"] }
    end
  end

  def test_a_save_mentions_the_callback_it_runs
    with_repo do |repo|
      callback_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "record_standins.rb" => RECORD_STANDINS,
        "loan_spec.rb" => <<~TEST
          require_relative "record_standins"
          require "loan"

          RSpec.describe Loan do
            include Factories

            it("creates") { expect(Loan.create!.saves).to eq(1) }
            it("builds a factory") { expect(create(:loan).saves).to eq(1) }
          end
        TEST
      })

      doc = execute(repo, tests)

      ids = doc["methods"].select { |method| %w[Loan#checked? Loan#count_save].include?(method["name"]) }.map { |method| method["id"] }
      rows = doc["tests"].to_h { |test| [test["name"], test.values_at("mentions", "method_ids")] }
      assert_equal({ "Loan creates" => [%w[Loan.create! saves], ids], "Loan builds a factory" => [%w[create(:loan) saves], ids] }, rows)
      doc["tests"].each { |test| assert_includes test["tags"], "touches:changed_method", test["name"] }
    end
  end

  # The request spec of a Grape API names its endpoint only by the verb and
  # path it sends, so that example is tied to the endpoint, as in Minitest.
  def test_a_request_an_example_sends_mentions_the_endpoint_it_reaches
    with_repo do |repo|
      api = ->(args) { %(class Things < Grape::API\n  resource :things do\n    route_param :id do\n      post "/refresh" do\n        RefreshWorker.perform_async(#{args})\n      end\n    end\n  end\nend\n) }
      repo.write("app/apis/things.rb", api.(%({ "id" => params[:id] })))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("app/apis/things.rb", api.(%({ "id" => params[:id], "notify" => true })))
      repo.commit("Notify on refresh.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "things_spec.rb" => <<~RUBY })
        RSpec.describe "Things" do
          def post(path) = File.read("app/apis/things.rb").include?("notify") ? 500 : 201

          it("refreshes") { expect(post("/api/things/7/refresh")).to eq(201) }
          it("lists") { expect(1).to eq(1) }
        end
      RUBY

      doc = execute(repo, tests)

      rows = doc["tests"].to_h { |test| [test["name"], test.values_at("disposition", "method_id")] }
      assert_equal({ "Things refreshes" => ["reported", "m01"], "Things lists" => ["no_signal", nil] }, rows)
    end
  end

  def test_an_example_named_like_a_load_row_is_rerun
    with_repo do |repo|
      cart_history(repo)
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "cart_spec.rb" => %(require "rails_helper"\n\nRSpec.describe(Cart) { it("#load") { expect(Cart.new([1]).total).to eq(1) } }\n) })

      row = execute(repo, tests, reruns: 1)["tests"].fetch(0)

      assert_equal ["Cart #load", ["fail"]], [row["name"], row.fetch("reruns", []).map { |again| again["status"] }]
    end
  end

  # The fixture has no Gemfile. A system install of jitcatch would let
  # its child Ruby load the launcher even when RUBYLIB is not passed.
  def without_installed_launcher(&block)
    Dir.mktmpdir do |home|
      FileUtils.mkdir_p([File.join(home, "gems"), File.join(home, "specifications")])
      %w[rspec-core rspec-support rspec-expectations diff-lcs].each do |name|
        spec = Gem::Specification.find_by_name(name)
        File.symlink(spec.full_gem_path, File.join(home, "gems", spec.full_name))
        File.symlink(spec.loaded_from, File.join(home, "specifications", File.basename(spec.loaded_from)))
      end
      with_env({ "GEM_HOME" => home, "GEM_PATH" => home }, &block)
    end
  end

  def execute(repo, tests, reruns: 0)
    raw = JitCatch::Runner.run(repo.dir, "base", "HEAD", tests, reruns: reruns, timeout: 20)
    JitCatch::Assessor.apply(raw)
  end
end
