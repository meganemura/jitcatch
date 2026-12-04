# frozen_string_literal: true

require_relative "../test_helper"

class TestCLI < Minitest::Test
  def test_context_and_run_commands
    with_repo do |repo|
      repo.write("lib/box.rb", <<~RUBY)
        class Box
          LIMIT = 10
          def n
            LIMIT
          end
        end
      RUBY
      repo.commit("Initial box", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/box.rb", <<~RUBY)
        class Box
          LIMIT = 5
          def n
            LIMIT
          end
        end
      RUBY
      repo.commit("Lower LIMIT from 10 to 5.", date: "2026-02-12T00:00:00Z")

      stdout, stderr, status = cli("context", "--repo", repo.dir, "base", "HEAD")
      assert_equal 0, status, stderr
      assert_equal "", stderr
      assert_includes stdout, "jitcatch context"
      assert_includes stdout, "Box::LIMIT"
      json, json_err, json_status = cli("context", "--json", "--repo", repo.dir, "base", "HEAD")
      assert_equal 0, json_status, json_err
      parsed = JSON.parse(json)
      assert_equal "context", parsed["command"]
      assert_equal "Box::LIMIT", parsed["constants"].fetch(0)["name"]

      tests = File.join(repo.dir, "candidates")
      write_tests(tests, {
        "n_test.rb" => <<~RUBY
          require "minitest/autorun"
          require "box"

          class NTest < Minitest::Test
            def test_n_was_ten
              assert_equal 10, Box.new.n
            end
          end
        RUBY
      })
      run_out, run_err, run_status = cli("run", "--repo", repo.dir, "--reruns", "0", "--workers", "2", "base", "HEAD", tests)
      assert_equal 0, run_status, run_err
      assert_includes run_out, "counts "
      assert_includes run_out, "jitcatch run"

      json_run, json_run_err, json_run_status = cli(
        "run", "--json", "--repo", repo.dir, "--reruns", "0", "--env", "B_VAR", "--env", "A_VAR", "--env", "B_VAR", "base", "HEAD", tests
      )
      assert_equal 0, json_run_status, json_run_err
      assert_equal %w[A_VAR B_VAR], JSON.parse(json_run)["env"]
      report = File.join(repo.dir, "run.json")
      File.write(report, json_run)
      assessed, assessed_err, assessed_status = cli("assess", "--json", report)
      assert_equal 0, assessed_status, assessed_err
      assert_equal JSON.parse(json_run)["counts"], JSON.parse(assessed)["counts"]

      usage, _err, usage_status = cli("nope")
      assert_equal 1, usage_status
      assert_equal "", usage
    end
  end

  def test_help
    stdout, stderr, status = cli
    assert_equal 0, status
    assert_equal "", stderr
    assert_includes stdout, "never calls an LLM"
    assert_equal [stdout, "", 0], cli("--help")
    %w[context run assess].each do |command|
      assert_equal [stdout, "", 0], cli(command, "--help"), command
    end
  end

  def test_version
    out, err, status = cli("--version")
    assert_equal ["", 0], [err, status]
    assert_match(/\Ajitcatch #{Regexp.escape(JitCatch::VERSION)}( \(\h{7,}\))?\n\z/, out)
    assert_equal cli("--version"), cli("-v")
    assert_includes cli.first, "jitcatch --version"
  end

  def test_usage_errors_exit_1_and_git_errors_exit_2
    with_repo do |repo|
      repo.write("a.rb", "A = 1\n")
      repo.commit("a", date: "2026-02-11T00:00:00Z")
      {
        %w[context base] => "usage: jitcatch context BASE HEAD",
        %w[run base HEAD] => "usage: jitcatch run BASE HEAD TESTS_DIR",
        %w[assess] => "usage: jitcatch assess RUN.json",
        %w[context --bogus x base HEAD] => "unknown option: --bogus",
        %w[context --repo] => "--repo requires a value",
        %w[run --coverage c.json base HEAD t] => "unknown option: --coverage",
        %w[run --reruns x base HEAD t] => "--reruns requires an integer",
        %w[run --timeout 0 base HEAD t] => "--timeout must be >= 1",
        %w[run --workers 0 base HEAD t] => "--workers must be >= 1",
        # 1 passes both bounds, so the run gets as far as the missing directory.
        %w[run --timeout 1 --workers 1 base HEAD t] => "tests directory not found: t",
        %w[run --serial --workers 2 base HEAD t] => "--serial runs one process at a time, so it takes no --workers above 1",
        %w[run --serial base HEAD t] => "tests directory not found: t",
        %w[context --serial base HEAD] => "unknown option: --serial",
        %w[context --setup true base HEAD] => "unknown option: --setup",
        %w[run --setup] => "--setup requires a value",
        %w[run --setup true base HEAD t] => "tests directory not found: t",
        %w[run --env 1X base HEAD t] => "--env needs a variable name, not 1X",
        %w[run --env DB_PORT=55801 base HEAD t] => "--env takes a name and reads its value from your shell, as each rerun line does: run export DB_PORT=<value>, then pass --env DB_PORT",
        %w[run --env LANG base HEAD t] => "--env cannot pass LANG: jitcatch sets it",
        %w[run --env BUNDLE_GEMFILE base HEAD t] => "--env cannot pass BUNDLE_GEMFILE: jitcatch sets it",
        %w[run --env TEST_ENV_NUMBER base HEAD t] => "--env cannot pass TEST_ENV_NUMBER: jitcatch sets it",
        %w[assess missing.json] => "run json not found: missing.json",
        %w[context --number-database-url base HEAD] => "unknown option: --number-database-url",
        %W[run --number-database-url base HEAD #{repo.dir}] => "--number-database-url numbers the DATABASE_URL that --env passes, so pass --env DATABASE_URL"
      }.each do |args, message|
        assert_equal ["", "jitcatch: #{message}\n", 1], cli(*args), args.join(" ")
      end
      # Two refs reach git, so the error names the one that failed.
      assert_equal ["", "jitcatch: BASE nope names no commit (git rev-parse: fatal: Needed a single revision)\n", 2],
        cli("context", "--repo", repo.dir, "nope", "HEAD")
      assert_equal ["", "jitcatch: HEAD nope names no commit (git rev-parse: fatal: Needed a single revision)\n", 2],
        cli("run", "--repo", repo.dir, "HEAD", "nope", repo.dir)
      assert_equal ["", "jitcatch: BASE nope^ names no commit (git rev-parse: fatal: Needed a single revision)\n", 2],
        cli("context", "--repo", repo.dir, "nope^", "HEAD")
    end
  end

  def test_run_stops_when_neither_side_can_load_its_bundle
    with_repo do |repo|
      repo.write("Gemfile", %(source "https://rubygems.org"\ngem "jitcatch_absent_gem", "9.9.9"\n))
      repo.write("lib/flag.rb", "module Flag\n  ON = true\nend\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("lib/flag.rb", "module Flag\n  ON = false\nend\n")
      repo.commit("Turn the flag off.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "flag_test.rb" => %(require "minitest/autorun"\nrequire "flag"\n\nclass FlagTest < Minitest::Test\n  def test_on = assert(Flag::ON)\nend\n) })
      base, head = %w[base HEAD].map { |ref| repo.git("rev-parse", ref).strip }
      command = %(ruby -e 'require "bundler/setup"; require "minitest"')
      missing = "Could not find gem 'jitcatch_absent_gem (= 9.9.9)' in locally installed gems."

      (text_out, text_err, text_status), (json_out, json_err, json_status) = without_bundler_settings do
        [cli("run", "--repo", repo.dir, "base", "HEAD", tests), cli("run", "--json", "--repo", repo.dir, "base", "HEAD", tests)]
      end

      # Every exit 3 prints its report on stdout, as a run whose rows all
      # timed out does.
      assert_equal [3, ""], [text_status, text_err]
      assert_equal <<~TEXT, text_out
        jitcatch: setup failed, so no test ran; a test cannot pass or fail on a side that cannot load
        base #{base}
        head #{head}
        ruby #{RUBY_VERSION} #{RbConfig.ruby}
        setup base failed: #{command}
          #{missing}
        setup head failed: #{command}
          #{missing}
        Run that command with that Ruby in a checkout of that side, fix what it says (often `bundle install` there; a bundle installed for another Ruby reads as gems not installed), and run jitcatch again.
      TEXT
      assert_equal [3, ""], [json_status, json_err]
      side = ->(name, sha) { { "side" => name, "commit" => sha, "command" => command, "stderr" => [missing], "not_passed" => [] } }
      assert_equal(
        { "version" => JitCatch::VERSION, "command" => "run", "error" => "setup_failed", "stage" => "setup", "rails_app" => false, "ruby" => { "version" => RUBY_VERSION, "path" => RbConfig.ruby }, "base" => base, "head" => head,
          "setup_failed" => [side.("base", base), side.("head", head)] },
        JSON.parse(json_out)
      )
    end
  end

  # A run whose every file timed out compared nothing, so it must not read
  # like a clean change. The child gets only the names --env passes, and a
  # name the code reads is a common reason for the wait. A proxy setting
  # counts only once the code loads a network library.
  def test_run_exits_3_when_every_row_timed_out_and_names_what_the_child_did_not_get
    with_repo do |repo|
      repo.write("lib/flag.rb", %(module Flag\n  def self.ok = ENV.fetch("JITCATCH_SLOW_SERVICE", "") != ""\nend\n))
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("README.md", "head\n")
      repo.commit("Touch readme.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "slow_test.rb" => %(require "minitest/autorun"\nrequire "flag"\n\nclass SlowTest < Minitest::Test\n  def test_slow\n    #{block_until_killed(repo.dir)}\n    assert Flag.ok && ENV["JITCATCH_CANDIDATE_FLAG"] && ENV["TERM"]\n  end\nend\n) })

      # TERM is a name jitcatch sets itself, so --env cannot pass it.
      out, err, status = with_parent_env("JITCATCH_SLOW_SERVICE" => "on", "JITCATCH_CANDIDATE_FLAG" => "1", "TERM" => "xterm", "HTTPS_PROXY" => "http://proxy.invalid:3128") do
        cli("run", "--repo", repo.dir, "--timeout", "1", "base", "HEAD", tests, finished_in_time: blocked_children_time_out(repo.dir))
      end

      assert_equal [3, ""], [status, err]
      assert_equal "jitcatch: no row ran to a result on both sides (1 of 1 timed out), so this run cannot tell base from head\n", out.lines.first
      assert_includes out, "    hint: base and head timed out after 1s; jitcatch did not pass JITCATCH_CANDIDATE_FLAG JITCATCH_SLOW_SERVICE, so add --env JITCATCH_CANDIDATE_FLAG --env JITCATCH_SLOW_SERVICE if the file needs them, then raise --timeout if it needs longer\n" \
        "counts "
      refute_includes out, "Rails", "a gem with no config/application.rb"

      File.write(File.join(tests, "slow_test.rb"), File.read(File.join(tests, "slow_test.rb")).sub(%(require "flag"\n), %(require "flag"\nrequire "net/http"\n)))
      json, _err, json_status = with_parent_env("JITCATCH_SLOW_SERVICE" => "on", "HTTPS_PROXY" => "http://proxy.invalid:3128") do
        cli("run", "--json", "--repo", repo.dir, "--timeout", "1", "--env", "JITCATCH_SLOW_SERVICE", "base", "HEAD", tests, finished_in_time: blocked_children_time_out(repo.dir))
      end
      doc = JSON.parse(json)
      assert_equal [3, 1, ["HTTPS_PROXY"], false], [json_status, doc["untested"], doc["env_not_passed"], doc["rails_app"]]
    end
  end

  # A Rails app boots and loads db/schema.rb in each new checkout, which
  # takes longer than a gem's test file, so its run waits longer unless the
  # caller names a timeout.
  def test_run_waits_60_seconds_for_a_rails_app_and_10_for_anything_else
    with_repo do |repo|
      repo.write("lib/flag.rb", "module Flag; def self.ok = true; end\n")
      repo.commit("base", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      repo.write("README.md", "head\n")
      repo.commit("Touch readme.", date: "2026-02-12T00:00:00Z")
      tests = File.join(repo.dir, "candidates")
      write_tests(tests, { "flag_test.rb" => %(require "minitest/autorun"\nrequire "flag"\n\nclass FlagTest < Minitest::Test\n  def test_ok = assert(Flag.ok)\nend\n) })
      timeout = ->(*options) { JSON.parse(cli("run", "--json", "--repo", repo.dir, "--reruns", "0", *options, "base", "HEAD", tests)[0])["timeout_s"] }

      assert_equal 10, timeout.call
      repo.write("config/application.rb", "module App; end\n")
      repo.commit("Make it a Rails app.", date: "2026-02-13T00:00:00Z")
      assert_equal [60, 5], [timeout.call, timeout.call("--timeout", "5")]
    end
  end

  # A gem installed from git is a checkout, so its version line can name
  # the commit a quoted output came from.
  def test_version_names_the_commit_of_the_checkout_it_runs_from
    root = File.expand_path("../..", __dir__)
    version = ->(dir) { Open3.capture3(RbConfig.ruby, File.join(dir, "bin/jitcatch"), "--version").first }
    with_repo do |repo|
      %w[bin lib].each { |dir| FileUtils.cp_r(File.join(root, dir), repo.dir) }
      repo.commit("copy", date: "2026-02-11T00:00:00Z")
      vendored = File.join(repo.dir, "vendor/jitcatch")
      FileUtils.mkdir_p(vendored)
      %w[bin lib].each { |dir| FileUtils.cp_r(File.join(root, dir), vendored) }

      assert_equal "jitcatch #{JitCatch::VERSION} (#{repo.git("rev-parse", "--short", "HEAD").strip})\n", version.(repo.dir)
      assert_equal "jitcatch #{JitCatch::VERSION}\n", version.(vendored), "a copy inside another project names no commit"
    end
  end

  def test_assess_rejects_a_run_that_stopped_on_setup
    Dir.mktmpdir("jitcatch-assess-") do |dir|
      path = File.join(dir, "run.json")
      File.write(path, JSON.generate({ "command" => "run", "error" => "setup_failed", "setup_failed" => [] }))
      assert_equal ["", "jitcatch: run json is a run that stopped on a setup failure, so it has no tests to assess\n", 1], cli("assess", path)
    end
  end

  def test_assess_rejects_a_file_that_is_not_a_run_object
    Dir.mktmpdir("jitcatch-assess-") do |dir|
      list = File.join(dir, "list.json")
      File.write(list, "[]")
      assert_equal ["", "jitcatch: run json must be an object\n", 1], cli("assess", list)
      broken = File.join(dir, "broken.json")
      File.write(broken, "{")
      out, err, status = cli("assess", broken)
      assert_equal ["", 1], [out, status]
      assert_match(/\Ajitcatch: run json is not JSON: /, err)
    end
  end

  def test_bin_exits_with_the_cli_status
    bin = File.expand_path("../../bin/jitcatch", __dir__)
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, bin, "nope")
    assert_equal 1, status.exitstatus
    assert_equal "", stdout
    assert_match(/\Ajitcatch: unknown command: nope\n/, stderr)
  end

  # No Ruby older than 3.3 is installed here, so the child reports one.
  def test_bin_names_the_ruby_it_needs_on_an_older_ruby
    bin = File.expand_path("../../bin/jitcatch", __dir__)
    older = %(Object.send(:remove_const, :RUBY_VERSION); RUBY_VERSION = "2.6.10"; ARGV.replace(["--version"]); load #{bin.dump})
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-W0", "-e", older)
    assert_equal ["", "jitcatch needs Ruby 3.3 or newer; this is ruby 2.6.10 at #{RbConfig.ruby}\n", 1],
                 [stdout, stderr, status.exitstatus]
  end

  def test_context_reads_non_ascii_git_output_under_the_c_locale
    with_repo do |repo|
      repo.write("lib/box.rb", "class Box\n  def n\n    10\n  end\nend\n")
      repo.commit("Initial box", date: "2026-02-11T00:00:00Z")
      repo.branch("base")
      File.binwrite(File.join(repo.dir, "lib/box.rb"), "class Box\n  def n\n    # caf\xC3\xA9 \xFF\n    5\n  end\nend\n".b)
      repo.commit("Lower n for the café.", date: "2026-02-12T00:00:00Z")

      bin = File.expand_path("../../bin/jitcatch", __dir__)
      stdout, stderr, status = Open3.capture3(
        { "LANG" => "C", "LC_ALL" => "C" }, RbConfig.ruby, bin, "context", "--repo", repo.dir, "base", "HEAD"
      )

      assert_equal [0, ""], [status.exitstatus, stderr]
      text = stdout.force_encoding(Encoding::UTF_8)
      assert_includes text, "  Lower n for the café.\n"
      assert_includes text, "# café ?\n"
    end
  end

  # Only the names under test, so the result does not depend on the
  # proxy or certificate settings of the machine that runs the suite.
  def with_parent_env(names)
    saved = ENV.to_h
    ENV.keys.grep(/proxy|\ASSL_CERT_|\ANODE_EXTRA_CA_CERTS\z/i).each { |key| ENV.delete(key) }
    names.each { |key, value| ENV[key] = value }
    yield
  ensure
    ENV.replace(saved)
  end

  def cli(*args, finished_in_time: nil)
    status = nil
    stdout, stderr = capture_io { status = JitCatch::CLI.start(args, finished_in_time: finished_in_time) }
    [stdout, stderr, status]
  end
  # A gem has no models, routes, or templates, so what the readers cannot
  # see there is only what any Ruby hides.
  def test_context_outside_rails_names_only_what_any_ruby_hides
    with_repo do |repo|
      repo.write("lib/calc.rb", "module Calc\n  LIMIT = 1\nend\n")
      repo.commit("Gem", date: "2026-11-01T00:00:00Z")
      repo.branch("base")
      repo.write("lib/calc.rb", "module Calc\n  LIMIT = 2\nend\n")
      repo.commit("Raise the limit", date: "2026-11-02T00:00:00Z")

      text, = cli("context", "--repo", repo.dir, "base", "HEAD")
      assert_includes text, "readers: (none)\n  not seen: dispatch names built at run time from data outside the source (a file, an argument); " \
                            "config read through ENV or a YAML file at load time\n"
    end
  end

  # A change read in many places prints the ten readers that score highest,
  # how many it left out, and the flag that prints them all.
  def test_context_shows_ten_readers_unless_asked_for_all
    with_repo do |repo|
      repo.write("app/models/loan.rb", "class Loan < ApplicationRecord\nend\n")
      repo.write("app/controllers/loans_controller.rb", "class LoansController < ApplicationController\n" +
        (1..12).map { |n| "  def a#{n}\n    Loan.find(#{n})\n  end\n" }.join + "end\n")
      repo.write("config/application.rb", "module Desk\n  class Application < Rails::Application\n  end\nend\n")
      repo.commit("App", date: "2026-11-01T00:00:00Z")
      repo.branch("base")
      repo.write("app/models/loan.rb", "class Loan < ApplicationRecord\n  default_scope { order(:due_on) }\nend\n")
      repo.commit("Order loans by due date", date: "2026-11-02T00:00:00Z")

      text, = cli("context", "--repo", repo.dir, "base", "HEAD")
      assert_includes text, "readers: 12 for 1 changed value, showing 10; --all-readers shows all\n"
      assert_equal 10, text.scan(/^    50 default_scope_query /).size
      assert_match(/^  not seen: receivers named unlike their model/, text)
      all, = cli("context", "--all-readers", "--repo", repo.dir, "base", "HEAD")
      assert_equal 12, all.scan(/^    50 default_scope_query /).size
      json = JSON.parse(cli("context", "--json", "--repo", repo.dir, "base", "HEAD").first)["readers"]
      assert_equal [10, 2], [json["rows"].size, json["omitted"]]
      assert_equal %w[also edited_by_change file id line mechanism rank rev score test value why], json["rows"].first.keys.sort
      assert_equal "Loan.default_scope", json["values"].first["value"]
      assert_equal 12, JSON.parse(cli("context", "--json", "--all-readers", "--repo", repo.dir, "base", "HEAD").first)["readers"]["rows"].size
    end
  end
end
