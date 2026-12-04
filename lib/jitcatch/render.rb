# frozen_string_literal: true
# rbs_inline: enabled

module JitCatch
  module Render
    module_function

    LONG_LINE = 100 #: Integer
    WINDOW = 30 #: Integer
    DIFF_KEYS = 4 #: Integer
    # The element diff keeps a table of this many cells.
    MAX_ELEMENT_PAIRS = 250_000 #: Integer

    # The readers a context shows unless `--all-readers` asks for every one.
    READERS_SHOWN = 10 #: Integer

    #: (doc doc, ?readers_limit: Integer?) -> String
    def context_text(doc, readers_limit: READERS_SHOWN)
      lines = [] #: Array[String]
      lines << "jitcatch context"
      lines << "version #{doc["version"]}"
      lines << "base #{doc["base"]}"
      lines << "head #{doc["head"]}"
      lines.concat(warning_lines(doc))
      lines << "existing_tests #{doc["existing_tests_via"]}"
      if doc["intent"].empty?
        lines << "intent: (none)"
      else
        lines << "intent:"
        doc["intent"].each { |line| lines << "  #{line}" }
      end
      lines << "files:"
      if doc["files"].empty?
        lines << "  (none)"
      else
        doc["files"].each { |file| lines << "  #{file["status"]} #{file["file"]}" }
      end
      lines.concat(dependency_lines(Array(doc["dependencies"])))
      lines.concat(constant_lines(doc["constants"]))
      lines.concat(method_lines(doc["methods"], reader_counts(doc["readers"])))
      unlisted = Array(doc["unlisted_code"]) #: Array[doc]
      unlisted.each do |entry|
        ranges = entry["lines"].map { |first, last| first == last ? first.to_s : "#{first}-#{last}" }
        lines << "top-level code changed, not listed: #{entry["file"]}:#{ranges.join(",")}"
      end
      lines.concat(reader_lines(shown_readers(doc["readers"], readers_limit))) if doc["readers"]
      lines.concat(entrypoint_lines(doc["entrypoints"]))
      skipped = Array(doc["factories_skipped"]) #: Array[doc]
      unless skipped.empty?
        lines << "factories_skipped:"
        skipped.each { |factory| lines << "  #{factory["file"]}:#{factory["line"]} factory#{factory["name"] && " :#{factory["name"]}"}: #{factory["reason"]}" }
      end
      unless doc["parse_errors"].empty?
        lines << "parse_errors:"
        doc["parse_errors"].each { |err| lines << "  #{err["ref"]} #{err["file"]} #{err["message"]}" }
      end
      finish(lines)
    end

    #: (doc doc, ?readers_limit: Integer?) -> doc
    def context_json(doc, readers_limit: READERS_SHOWN)
      doc = doc.merge("readers" => shown_readers(doc["readers"], readers_limit)) if doc["readers"]
      { "command" => "context" }.merge(doc)
    end

    # How many readers each changed value has, by its id.
    #: (doc? readers) -> Hash[String, Integer]
    def reader_counts(readers)
      values = Array(readers && readers["values"]) #: Array[doc]
      values.select { |value| value["id"] }.to_h { |value| [value["id"], value["readers"]] }
    end

    # The highest-scored rows, and how many the limit left out.
    #: (doc readers, Integer? limit) -> doc
    def shown_readers(readers, limit)
      rows = limit ? readers["rows"].first(limit) : readers["rows"]
      readers.merge("rows" => rows, "omitted" => readers["rows"].size - rows.size)
    end

    # Rows go under the value they read, values in the order the change
    # lists them; a value keeps its line when the limit shows none of its rows.
    #: (doc readers) -> Array[String]
    def reader_lines(readers)
      read = readers["values"].select { |value| value["readers"].positive? }
      return ["readers: (none)", "  not seen: #{readers["not_seen"].join("; ")}"] if read.empty?

      total = readers["rows"].size + readers["omitted"]
      more = readers["omitted"].positive? ? ", showing #{readers["rows"].size}; --all-readers shows all" : ""
      lines = ["readers: #{total} for #{read.size} changed #{read.size == 1 ? "value" : "values"}#{more}"]
      read.each do |value|
        id = value["id"] ? " #{value["id"]}" : ""
        lines << "  #{value["value"]} (#{value["change"]}) #{value["kind"]}#{id} #{value["rev"][0, 7]}:#{value["file"]}:#{value["line"]} readers=#{value["readers"]}"
        readers["rows"].select { |row| row["value"] == value["value"] }.each do |row|
          lines << "    #{row["score"]} #{row["mechanism"]} #{row["rev"][0, 7]}:#{row["file"]}:#{row["line"]}"
          lines << "      note: this line is itself part of BASE..HEAD" if row["edited_by_change"]
          lines << "      rank: #{row["rank"]}"
          lines << "      why: #{row["why"]}"
          lines << "      also: #{row["also"].join(", ")}" unless row["also"].empty?
          lines << "      test: #{row["test"]}"
        end
      end
      lines << "  not seen: #{readers["not_seen"].join("; ")}"
    end

    #: (doc doc) -> String
    def run_text(doc)
      lines = [] #: Array[String]
      lines.concat(untested_lines(doc)) if Assessor.untested_run?(doc)
      lines << "jitcatch run"
      lines << "version #{doc["version"]}"
      lines << "base #{doc["base"]}"
      lines << "head #{doc["head"]}"
      lines.concat(directory_lines(doc))
      lines.concat(warning_lines(doc))
      lines.concat(no_table_warning_lines(doc))
      lines << "reruns #{doc["reruns"]}"
      lines << "timeout_s #{doc["timeout_s"]}"
      lines << "setup #{doc["setup"]}" if doc["setup"]
      lines << "setup_timeout_s #{doc["setup_timeout_s"]}" if doc["setup_timeout_s"]
      lines << "serial" if doc["serial"]
      lines << "numbered_databases #{doc["numbered_databases"].join(" ")}" unless doc["numbered_databases"].to_a.empty?
      lines << "env #{doc["env"].join(" ")}" unless doc["env"].to_a.empty?
      lines << "env_unset #{doc["env_unset"].join(" ")} (a note, not an error: the shell does not set #{them(doc["env_unset"])}, so each side ran with the code's own default)" unless doc["env_unset"].to_a.empty?
      bundles = doc["bundle"].to_h #: Hash[String, String]
      bundles.each { |side, bundle| lines << "bundle #{side} #{bundle}" unless bundle == "none" }
      lines << "test_files_omitted #{doc["test_files_omitted"]}" unless doc["test_files_omitted"].to_i.zero?
      lines << "tests:"
      if doc["tests"].empty?
        lines << "  (none)"
      else
        doc["tests"].each do |test|
          lines << "  #{test_line(test)}"
          lines.concat(rerun_lines(test)) if test["disposition"] == "flaky"
          lines.concat(timeout_lines(test, doc))
          lines.concat(base_failure_lines(test, doc))
          lines.concat(server_error_lines(test, doc))
        end
      end
      lines << counts_line(doc["counts"])
      lines.concat(assess_body(doc))
      finish(lines)
    end

    #: (doc doc) -> doc
    def run_json(doc)
      doc
    end

    #: (doc doc) -> String
    def setup_failed_text(doc)
      load = doc["stage"] == "load"
      command = doc["stage"] == "setup_command"
      lines = [if load
        "jitcatch: every candidate file failed to load on both sides, so no row can tell base from head"
      elsif command
        "jitcatch: --setup failed, so no test ran"
      else
        "jitcatch: setup failed, so no test ran; a test cannot pass or fail on a side that cannot load"
      end]
      lines << "base #{doc["base"]}"
      lines << "head #{doc["head"]}"
      lines.concat(directory_lines(doc))
      lines << "ruby #{doc.dig("ruby", "version")} #{doc.dig("ruby", "path")}"
      doc["setup_failed"].each do |failure|
        lines << "#{load ? "load" : "setup"} #{failure["side"]} failed: #{failure["command"]}"
        failure["stderr"].each { |line| lines << "  #{line}" }
        names = failure["not_passed"]
        lines << "  not passed: #{names.join(" ")} (add #{env_flags(names)})" unless names.empty?
        database = Array(failure["database_not_passed"]) #: Array[String]
        lines << "  the database refused the connection, and jitcatch did not pass #{database.join(" ")} from your shell: add #{env_flags(database)}" unless database.empty?
      end
      lines << if command
        "Run that command in a checkout of that side, with its TEST_ENV_NUMBER and the variables --env passes, fix what it says, and run jitcatch again."
      elsif load
        rails = " A file git ignores, such as config/master.key, is not in the checkouts jitcatch makes; pass its value with --env, such as RAILS_MASTER_KEY." if doc["rails_app"]
        "Run that command from #{doc["directory"] ? "#{doc["directory"]}/ in the repository" : "the repository root"} with that side checked out, fix what it says (often a database, a credential, or a service the app needs at boot), and run jitcatch again.#{rails}"
      else
        "Run that command with that Ruby in a checkout of that side, fix what it says (often `bundle install` there; a bundle installed for another Ruby reads as gems not installed), and run jitcatch again."
      end
      finish(lines)
    end

    #: (doc doc) -> String
    def assess_text(doc)
      lines = [] #: Array[String]
      lines << "jitcatch assess"
      lines << "version #{doc["version"]}"
      lines << "base #{doc["base"]}"
      lines << "head #{doc["head"]}"
      lines.concat(directory_lines(doc))
      lines.concat(warning_lines(doc))
      lines << counts_line(doc["counts"])
      lines.concat(assess_body(doc))
      finish(lines)
    end

    # A run from a directory inside the repository says which, since its
    # rerun lines and its tests directory are named from there, while each
    # file of the change is named from the repository root.
    #: (doc doc) -> Array[String]
    def directory_lines(doc)
      dir = doc["directory"]
      dir ? ["directory #{dir} (candidates, the bundle check, and each rerun line run here; file paths are from the repository root)"] : []
    end

    #: (doc doc) -> doc
    def assess_json(doc)
      {
        "command" => "assess",
        "version" => doc["version"],
        "base" => doc["base"],
        "head" => doc["head"],
        "warnings" => Array(doc["warnings"]),
        "counts" => doc["counts"],
        "candidates" => candidate_rows(doc)
      }
    end

    #: (doc obj) -> String
    def dump(obj)
      JSON.pretty_generate(obj) + "\n"
    end

    #: (doc doc) -> Array[String]
    def warning_lines(doc)
      warnings = Array(doc["warnings"]) #: Array[String]
      warnings.map { |warning| "warning: #{warning}" }
    end

    #: (Array[doc] dependencies) -> Array[String]
    def dependency_lines(dependencies)
      return [] if dependencies.empty?

      ["dependencies:", *dependencies.map { |dep| "  #{dep["gem"]} #{dep["old"] || "(none)"} -> #{dep["new"] || "(none)"}" }]
    end

    #: (Array[doc] constants) -> Array[String]
    def constant_lines(constants)
      if constants.empty?
        ["constants: (none)"]
      else
        lines = ["constants:"]
        constants.each do |const|
          moved = const["moved_from"] ? " moved_from=#{const["moved_from"]}" : ""
          lines << "  [#{const["id"]}] #{const["change"]} #{const["name"]} #{const["file"]}:#{const["start_line"]}#{moved}"
          lines << "    old: #{const["old_source"] || "(none)"}"
          lines << "    new: #{const["new_source"] || "(none)"}"
          read_by = const["read_by"].empty? ? "(none)" : const["read_by"].join(", ")
          lines << "    read_by: #{read_by}"
        end
        lines
      end
    end

    #: (Array[doc] methods, ?Hash[String, Integer] readers) -> Array[String]
    def method_lines(methods, readers = {})
      if methods.empty?
        ["methods: (none)"]
      else
        lines = ["methods:"]
        methods.each do |method|
          via = method["via_constant"] ? " via=#{method["via_constant"]}" : ""
          via += " moved_from=#{method["moved_from"]}" if method["moved_from"]
          lines << "  [#{method["id"]}] #{method["change"]} #{method["name"]} #{method["file"]}:#{method["start_line"]}-#{method["end_line"]} signature=#{method["signature"]} visibility=#{method["visibility"]}#{via}"
          lines << "    callsites: #{format_callsites(method, readers.fetch(method["id"], 0))}"
          unless method["reachable_from"].empty?
            lines << "    reachable_from: #{method["reachable_from"].join(", ")}"
          end
          unless method["dynamic_callers"].to_a.empty?
            lines << "    dynamic_callers: #{method["dynamic_callers"].map { |caller| "#{caller["from"]} (#{caller["name"]})" }.join(", ")}"
          end
          lines << "    built_by: #{method["builders"].join(", ")}" unless method["builders"].to_a.empty?
          lines << "    run_by: #{method["run_by"].join(", ")} (#{method["callbacks"].join(", ")})" unless method["run_by"].to_a.empty?
          lines << "    tests: #{format_tests(method["existing_tests"], method["existing_tests_omitted"].to_i)}"
          unless method["entry_point_tests"].empty?
            hits = method["entry_point_tests"].map { |hit| "#{hit["file"]} via #{hit["entry_points"].join(", ")}" }
            lines << "    entry_point_tests: #{hits.join("; ")}"
          end
          lines.concat(source_lines(method))
        end
        lines
      end
    end

    #: (Array[doc] entrypoints) -> Array[String]
    def entrypoint_lines(entrypoints)
      return ["entrypoints: (none)"] if entrypoints.empty?

      lines = [] #: Array[String]
      entrypoints.each do |entry|
        lines << "entrypoints #{entry["class"]}:"
        entry["methods"].each { |method| lines << "  #{method["name"]} #{method["role"]}" }
        lines << "  (+#{entry["omitted"]} more)" if entry["omitted"].to_i.positive?
      end
      lines
    end

    # A method nothing calls by name can still be read: say so where an
    # empty list would read as nothing reaching it.
    #: (doc method, ?Integer readers) -> String
    def format_callsites(method, readers = 0)
      return "(none)" if method["callsites"].empty? && readers.zero?
      return "(none by name; #{readers} under readers:)" if method["callsites"].empty?

      # A template's call site is made from the template, which its path already names.
      text = method["callsites"].map { |site|
        place = "#{site["file"]}:#{site["line"]}"
        site["enclosing"] == site["file"] ? place : "#{place} #{site["enclosing"]}"
      }.join("; ")
      omitted = method["callsites_omitted"].to_i
      omitted.positive? ? "#{text} (+#{omitted} more)" : text
    end

    #: (Array[doc] tests, ?Integer omitted) -> String
    def format_tests(tests, omitted = 0)
      return "(none)" if tests.empty?

      text = tests.map { |test|
        if test["via"] == "coverage"
          "#{test["file"]} coverage #{test["test"]}"
        elsif %w[builder callback route].include?(test["via"])
          "#{test["file"]} via #{test["calls"].join(", ")}"
        else
          "#{test["file"]} grep"
        end
      }.join("; ")
      omitted.positive? ? "#{text} (+#{omitted} more)" : text
    end

    #: (doc method) -> Array[String]
    def source_lines(method)
      old_src = method["old_source"]
      new_src = method["new_source"]
      if old_src == new_src
        ["    source:", *Text.indent(old_src, 6).split("\n")]
      else
        lines = [] #: Array[String]
        lines << "    old:"
        lines.concat(Text.indent(old_src, 6).split("\n"))
        lines << "    new:"
        lines.concat(Text.indent(new_src, 6).split("\n"))
        lines
      end
    end

    #: (doc test) -> String
    def test_line(test)
      method = test["method_id"] ? " #{test["method_id"]}" : ""
      place = test["line"] ? "#{test["file"]}:#{test["line"]}" : test["file"]
      "#{test["id"]} #{test["disposition"]} #{test["name"]} #{place}#{method}"
    end

    # A flaky row says which run moved and how: the outcome, or only the
    # message, as a random id in a printed record does. Base reruns only
    # when head failed the same way each time.
    #: (doc test) -> Array[String]
    def rerun_lines(test)
      head = test["head"] || {}
      head_lines = Text.message_lines(head["message"])
      head_reruns = Array(test["reruns"]) #: Array[doc]
      base_reruns = Array(test["base_reruns"]) #: Array[doc]
      reruns = head_reruns.each_with_index.map do |rerun, index|
        # The first line that moved says why the row is flaky.
        moved = Text.message_lines(rerun["message"]).find { |line| !head_lines.include?(line) }
        same = rerun.values_at("status", "error_class") == head.values_at("status", "error_class") && moved
        outcome = [rerun["status"], rerun["error_class"], ("(same outcome, message differs)" if same), moved || rerun["message_first_line"]]
        cut_line("    rerun #{index + 1}: #{outcome.reject { |part| part.to_s.empty? }.join(" ")}")
      end
      base = base_reruns.each_with_index.map do |rerun, index|
        outcome = [rerun["status"], rerun["error_class"], rerun["message_first_line"]].reject { |part| part.to_s.empty? }
        cut_line("    base rerun #{index + 1}: #{outcome.join(" ")}")
      end
      reruns + base
    end

    # The ways RSpec's `eq` on a status, rspec-rails' have_http_status, and
    # Minitest's assert_response say a response was a 500.
    SERVER_ERROR = /\A\s*got: \[?500\b|\binternal_server_error \(500\)|<500: Internal Server Error>/ #: Regexp

    # A Rails app rescues the error behind a 500 and logs it, so the
    # failure message alone never names the cause.
    #: (doc test, doc doc) -> Array[String]
    def server_error_lines(test, doc)
      return [] unless doc["rails_app"] && test["disposition"] == "reported"
      return [] unless test.dig("head", "message").to_s.lines.any? { |line| SERVER_ERROR.match?(line) }

      ["    hint: head answered 500, and a Rails app writes the error behind it to log/test.log; run the row's rerun line and read that log"]
    end

    # A row that failed on base is no candidate, so nothing else in the
    # text says what went wrong there.
    #: (doc test, doc doc) -> Array[String]
    def base_failure_lines(test, doc)
      base = test["base"]
      return [] unless test["disposition"] == "fail_on_base" && base && base["status"] != "timeout"

      first, *rest = message_lines(base)
      outcome = [base["status"], base["error_class"], first].reject { |part| part.to_s.empty? }
      lines = ["    base: #{outcome.join(" ")}", *rest.map { |line| "      #{line}" }, *head_outcome_lines(test)]
      return lines unless Assessor.no_table?(base)

      databases = base_databases(doc)
      into = databases.empty? ? "its test database" : databases.join(" and ")
      lines << "    hint: base found no table, so this row checked nothing; load base's schema into #{into}"
    end

    # A test written to pin what a change fixes fails on base by design, and
    # head's result is what it checks: `pass`, head's own failure, or that
    # head failed as base did.
    #: (doc test) -> Array[String]
    def head_outcome_lines(test)
      head = test["head"]
      return [] unless head

      same = %w[status error_class message].all? { |key| head[key] == test["base"][key] }
      return ["    head: #{head["status"]}, the same as base"] if same && head["status"] != "pass"

      first, *rest = message_lines(head)
      ["    head: #{[head["status"], head["error_class"], first].reject { |part| part.to_s.empty? }.join(" ")}", *rest.map { |line| "      #{line}" }]
    end

    # Only the numbered databases have names the reader can load a schema
    # into; the URL itself can hold a password, so it is never printed.
    #: (doc doc) -> Array[String]
    def untested_lines(doc)
      causes = Assessor::UNTESTED_CAUSES.keys & doc["tests"].flat_map { |test| Assessor.untested_causes(test, doc["timeout_s"]) }
      size = doc["tests"].size
      hidden = "#{doc["untested"]} of #{size} #{causes.join(" or ")}"
      lines = [if doc["untested"] == size
        "jitcatch: no row ran to a result on both sides (#{hidden}), so this run cannot tell base from head"
      else
        "jitcatch: no row compared base with head (#{hidden}, and #{size - doc["untested"]} failed on base), so this run cannot tell base from head"
      end]
      lines << "jitcatch: load #{schema_advice(doc)}" if causes.include?("found no table")
      lines
    end

    # A run that compared some rows says nothing on its first line, so the
    # rows the database hid would read as rows that checked something.
    #: (doc doc) -> Array[String]
    def no_table_warning_lines(doc)
      return [] if Assessor.untested_run?(doc)

      tests = Array(doc["tests"]) #: Array[doc]
      count = tests.count { |test| Assessor.untested_causes(test, doc["timeout_s"]).include?("found no table") }
      return [] if count.zero?

      rows = count == 1 ? "1 of #{doc["tests"].size} rows found no table on a side, so it checked" : "#{count} of #{doc["tests"].size} rows found no table on a side, so they checked"
      ["warning: #{rows} nothing; load #{schema_advice(doc)}"]
    end

    # Each side needs its own schema, which only a command run in each
    # checkout loads: `db:prepare` also loads seeds into a database it
    # makes, and `db:schema:load` alone fails on one nobody made.
    #: (doc doc) -> String
    def schema_advice(doc)
      numbered = doc["numbered_databases"].to_a
      into = numbered.empty? ? "each side's test database" : numbered.join(" and ")
      load = "`--setup 'bin/rails db:create db:schema:load'`"
      step = if doc["setup"]
        "`--setup` ran `#{doc["setup"]}`, yet the rows found no table; pass a command that loads each side's schema, as #{load} does"
      else
        "run jitcatch again with #{load}, which loads each side's schema into its own database"
      end
      "the schema into #{into}: #{step}, or call `ActiveRecord::Migration.maintain_test_schema!` in the test helper"
    end

    # Base takes the odd TEST_ENV_NUMBER of each pair of checkouts.
    #: (doc doc) -> Array[String]
    def base_databases(doc)
      doc["numbered_databases"].to_a.each_slice(2).map(&:first)
    end

    # A child that waits on the network or on a command an environment
    # variable names often lacks a name the parent has, which a longer
    # timeout does not fix, so the row names those first: a name --env
    # passed that the shell did not set, then a name jitcatch did not pass.
    # Only a Rails app loads db/schema.rb in each new checkout.
    #: (doc test, doc doc) -> Array[String]
    def timeout_lines(test, doc)
      sides = %w[base head].select { |side| test.dig(side, "status") == "timeout" }
      return [] if sides.empty?

      base_seconds = test.dig("base", "seconds")
      if Assessor.head_only_timeout?(test, doc["timeout_s"])
        return ["    hint: base passed in #{base_seconds}s; head did not finish in #{doc["timeout_s"]}s, so head may loop or wait forever"]
      end

      unset = Array(doc["env_unset"]) #: Array[String]
      not_passed = Array(doc["env_not_passed"]) #: Array[String]
      missing = [
        ("#{env_flags(unset)} passed nothing, because #{unset.join(" ")} #{unset.one? ? "is" : "are"} not set, so set #{them(unset)} if the file needs #{them(unset)}" unless unset.empty?),
        ("jitcatch did not pass #{not_passed.join(" ")}, so add #{env_flags(not_passed)} if the file needs #{them(not_passed)}" unless not_passed.empty?)
      ].compact
      wait = missing.empty? ? "raise --timeout if the file needs longer" : "#{missing.join("; ")}, then raise --timeout if it needs longer"
      rails = ", as a Rails app's first run in a new checkout can (it loads db/schema.rb)" if doc["rails_app"]
      took = ", and base passed in #{base_seconds}s" if base_seconds
      ["    hint: #{sides.join(" and ")} timed out after #{doc["timeout_s"]}s#{took}; #{wait}#{rails}"]
    end

    #: (Array[String] names) -> String
    def env_flags(names)
      names.map { |name| "--env #{name}" }.join(" ")
    end

    #: (Array[String] names) -> String
    def them(names)
      names.one? ? "it" : "them"
    end

    # The rerun line runs in the reader's shell, so it names the variables
    # the run took from jitcatch's, and no value: a DATABASE_URL can hold a
    # password, and a report is pasted where others read it.
    #: (doc doc) -> String?
    def rerun_env_line(doc)
      names = Array(doc["env"]) #: Array[String]
      return nil if names.empty?

      unset = Array(doc["env_unset"]) #: Array[String]
      "    rerun env: reads #{names.join(" ")} from your shell, as jitcatch run did#{"; #{unset.join(" ")} #{unset.one? ? "was" : "were"} unset, so the run used the code's own default" unless unset.empty?}"
    end

    #: (doc counts) -> String
    def counts_line(counts)
      "counts generated=#{counts["generated"]} no_signal=#{counts["no_signal"]} fail_on_base=#{counts["fail_on_base"]} candidates=#{counts["candidates"]} flaky=#{counts["flaky"]} discarded=#{counts["discarded"]} reported=#{counts["reported"]}"
    end

    #: (doc doc) -> Array[String]
    def assess_body(doc)
      rows = candidate_rows(doc)
      lines = ["assess:"]
      env_line = rerun_env_line(doc)
      if rows.empty?
        lines << "  (none)"
        return lines
      end
      methods = Array(doc["methods"]) #: Array[doc]
      names = methods.to_h { |item| [item["id"], item["name"]] }
      rows.each do |row|
        method = row["method_id"] || "-"
        lines << "  #{row["candidate_id"]} #{row["name"]} base=#{row["base_status"]} head=#{row["head_status"]} #{method} #{row["tags"].join(",")}"
        lines << "    #{guess_line(row, names, doc)}" if row["method_ids"].size > 1
        lines << "    #{out_of_date_line(row["out_of_date"])}" if row["out_of_date"]
        if (dynamic = row["dynamic_call"])
          lines << "    related: none, #{dynamic["from"]} sends #{dynamic["name"]} to a receiver the source does not name"
        end
        row["message_lines"].each { |line| lines << "    #{line}" }
        lines << "    cause: #{cause_line(row["cause"])}" if row["cause"]
        lines << "    rerun: #{row["rerun"]}" if row["rerun"]
        lines << env_line if row["rerun"] && env_line
      end
      lines
    end

    # An id alone sends the reader to the context brief to find what it
    # names. With no pick, no frame of head's failure is in a changed
    # method, so the value can come from a file the brief lists no method
    # for, such as a view.
    #: (doc row, Hash[String, String] names, doc doc) -> String
    def guess_line(row, names, doc)
      pool = row["method_ids"].map { |id| "#{names[id] || id} (#{id})" }
      if row["method_id"]
        return "related guess: #{names[row["method_id"]] || row["method_id"]} (#{row["method_id"]}), ranked first of #{pool.size}: #{pool.join(", ")}"
      end

      shas = %w[base head].map { |side| doc[side].to_s[0, 12] }.join(" ")
      "related guess: none; the test reaches #{pool.size} changed methods equally and no frame of head's failure is in one: #{pool.join(", ")}. " \
        "Next: find what makes head's value in them, or in a changed file that holds no method, such as a view: git diff --stat #{shas}"
    end

    OUT_OF_DATE = { "removed" => "was removed", "parameters" => "changed its parameters", "definition" => "changed its definition" }.freeze #: Hash[String, String]

    #: (doc stale) -> String
    def out_of_date_line(stale)
      at = stale["call"] ? "the call at #{stale["call"]}" : "the call"
      "candidate is out of date with head: #{stale["name"]} (#{stale["id"]}) #{OUT_OF_DATE.fetch(stale["change"])}; update #{at} to head's code, or drop the test"
    end

    #: (doc doc) -> Array[doc]
    def candidate_rows(doc)
      doc["tests"].select { |test| test["classification"] == "candidate" }.sort_by { |test| test["id"] }.map { |test|
        {
          "candidate_id" => test["candidate_id"],
          "id" => test["id"],
          "file" => test["file"],
          "line" => test["line"],
          "name" => test["name"],
          "rerun" => test["rerun"],
          "base_status" => test.dig("base", "status"),
          "head_status" => test.dig("head", "status"),
          "method_id" => test["method_id"],
          "method_ids" => Array(test["method_ids"]),
          "dynamic_call" => test["dynamic_call"],
          "out_of_date" => test["out_of_date"],
          "tags" => test["tags"],
          "disposition" => test["disposition"],
          "message_first_line" => test.dig("head", "message_first_line").to_s,
          "message" => test.dig("head", "message").to_s,
          "message_lines" => message_lines(test["head"]),
          "cause" => test.dig("head", "cause")
        }
      }
    end

    #: (doc? cause) -> String?
    def cause_line(cause)
      cause && [cause["error_class"], Failure.first_line(cause["message"])].reject(&:empty?).join(": ")
    end

    # A row keeps each line to this many characters; one Array printed
    # whole can fill tens of kilobytes.
    MESSAGE_LINE = 300 #: Integer

    #: (doc? head) -> Array[String]
    def message_lines(head)
      return [] if head.nil?

      failure_lines(head).map { |line| cut_line(line) }
    end

    # The end of a line often holds what differs, after a path or a value
    # both sides share, so a cut leaves out the middle.
    #: (String line) -> String
    def cut_line(line)
      return line if line.length <= MESSAGE_LINE

      half = MESSAGE_LINE / 2
      left = line.length - MESSAGE_LINE
      "#{line[0, half]}... (+#{left} #{left == 1 ? "character" : "characters"}; the whole message is in --json) ...#{line[-half..]}"
    end

    #: (doc head) -> Array[String]
    def failure_lines(head)

      lines = head["message"].to_s.lines.map(&:strip).reject(&:empty?)
      if lines[1]&.match?(/\AActual:/)
        lines.first(2)
      elsif lines[0]&.end_with?("exception expected, not") && lines[1]&.start_with?("Class: <")
        # assert_raises names the error that came on the next two lines.
        lines.first(3)
      elsif lines[0]&.start_with?("expected: ") && lines[1]&.start_with?("got: ")
        # RSpec's eq and eql print each side on its own line.
        expected = lines[0].delete_prefix("expected: ")
        actual = lines[1].delete_prefix("got: ")
        [expected, actual].all? { |text| text.length <= LONG_LINE } ? lines.first(2) : changed_pair(expected, actual)
      elsif lines[0]&.start_with?("expected ") && lines[1]&.start_with?("got ")
        # RSpec's be and equal compare identity and print each side unlabeled.
        lines.first(2)
      elsif lines[1]&.start_with?("expected: ") && lines[2]&.start_with?("got: ")
        # rspec-mocks names the call, then the arguments it wanted and got.
        lines.first(3)
      elsif lines[0] == "--- expected" && lines[1] == "+++ actual"
        # Minitest prints a unified diff when either side spans lines or is
        # long; its header says nothing, so show the first removed and added line.
        # A context line starts with a space, which strip would take away.
        changed = head["message"].to_s.lines.map(&:rstrip).reject(&:empty?).drop(2)
        removed = changed.index { |line| line.start_with?("-") }
        added = changed.index { |line| line.start_with?("+") }
        if removed && added && removed < added && changed[removed...added].all? { |line| line.start_with?("-") }
          changed_pair(changed[removed][1..], changed[added][1..])
        else
          # Lines that do not replace each other share no column.
          [removed, added].compact.map { |index| "#{changed[index][0]}#{shortened(changed[index][1..])}" }
        end
      elsif lines[0] && lines[0].length > MESSAGE_LINE && (changed = rspec_diff_changes(head["message"].to_s))
        [lines[0], *changed]
      else
        lines.first(1)
      end
    end

    # The removed and added lines of the Diff RSpec prints under a matcher's
    # message, such as have_attributes, whose one line shows both Hashes.
    #: (String message) -> Array[String]?
    def rspec_diff_changes(message)
      diff = message.lines.map(&:rstrip).drop_while { |line| line != "Diff:" }.drop(1)
      changed = diff.select { |line| line.match?(/\A[-+](?![-+]{2} )/) }
      changed.empty? ? nil : changed.first(2 * DIFF_KEYS)
    end

    # A long line, such as a whole Hash on one line, is hard to compare by
    # eye. Show the Hash entries that differ, or else a window around the
    # first column that differs. `message` in `--json` keeps the full text.
    #: (String expected, String actual) -> Array[String]
    def changed_pair(expected, actual)
      return ["-#{expected}", "+#{actual}"] if [expected, actual].all? { |text| text.length <= LONG_LINE }

      hash_entry_lines(expected, actual) || array_element_lines(expected, actual) || column_lines(expected, actual)
    end

    #: (String line) -> String
    def shortened(line)
      line.length > LONG_LINE ? "#{line[0, (2 * WINDOW) + 1]}..." : line
    end

    # The elements one Array literal has and the other lacks, by index, from
    # a longest common subsequence, so one inserted element is one line and
    # not a shift of every element after it.
    #: (String expected, String actual) -> Array[String]?
    def array_element_lines(expected, actual)
      old_items = array_elements(expected)
      new_items = array_elements(actual)
      return nil unless old_items && new_items && old_items.size * new_items.size <= MAX_ELEMENT_PAIRS

      changes = element_changes(old_items, new_items)
      return nil if changes.empty?

      shown = changes.first(DIFF_KEYS)
      more = changes.size > DIFF_KEYS ? " (+#{changes.size - DIFF_KEYS} more)" : ""
      lines = ["array elements differ: #{shown.map { |index, _, _| "[#{index}]" }.join(", ")}#{more}"]
      shown.each do |index, old_item, new_item|
        old_entry = "[#{index}] #{old_item}" if old_item
        new_entry = "[#{index}] #{new_item}" if new_item
        lines.concat(old_entry && new_entry ? changed_pair(old_entry, new_entry) : [old_entry && "-#{old_entry}", new_entry && "+#{new_entry}"].compact)
      end
      lines
    end

    # The source of each element of an Array literal, or nil when the text
    # is not one Array literal.
    #: (String text) -> Array[String]?
    def array_elements(text)
      result = Prism.parse(text)
      body = result.success? ? result.value.statements.body : [] #: Array[Prism::Node]
      node = body.first
      return nil unless body.size == 1 && node.is_a?(Prism::ArrayNode)

      node.elements.map(&:slice)
    end

    # Each change as [index, old element, new element]: a removed element
    # has no new one and an added one no old one. Within one run of changes,
    # the removed and added elements pair up in order, as replacements.
    #: (Array[String] old_items, Array[String] new_items) -> Array[[Integer, String?, String?]]
    def element_changes(old_items, new_items)
      lengths = Array.new(old_items.size + 1) { Array.new(new_items.size + 1, 0) }
      old_items.each_index.reverse_each do |i|
        new_items.each_index.reverse_each do |j|
          lengths[i][j] = old_items[i] == new_items[j] ? lengths[i + 1][j + 1] + 1 : [lengths[i + 1][j], lengths[i][j + 1]].max
        end
      end
      runs = [[[], []]] #: Array[[Array[[Integer, String]], Array[[Integer, String]]]]
      i = j = 0
      while i < old_items.size || j < new_items.size
        if i < old_items.size && j < new_items.size && old_items[i] == new_items[j]
          runs << [[], []]
          i += 1
          j += 1
        elsif j < new_items.size && (i == old_items.size || lengths[i][j + 1] > lengths[i + 1][j])
          runs.last[1] << [j, new_items[j]]
          j += 1
        else
          runs.last[0] << [i, old_items[i]]
          i += 1
        end
      end
      runs.flat_map do |removed, added|
        Array.new([removed.size, added.size].max) do |k|
          [(removed[k] || added[k]).first, removed[k]&.last, added[k]&.last]
        end
      end
    end

    #: (String expected, String actual) -> Array[String]?
    def hash_entry_lines(expected, actual)
      old_entries = hash_entries(expected)
      new_entries = hash_entries(actual)
      return nil unless old_entries && new_entries

      keys = (old_entries.keys + new_entries.keys).uniq.reject { |key| old_entries[key] == new_entries[key] }
      return nil if keys.empty?

      lines = ["hash keys differ: #{keys.first(DIFF_KEYS).join(", ")}#{" (+#{keys.size - DIFF_KEYS} more)" if keys.size > DIFF_KEYS}"]
      keys.first(DIFF_KEYS).each do |key|
        old_entry = "#{key} => #{old_entries[key]}" if old_entries.key?(key)
        new_entry = "#{key} => #{new_entries[key]}" if new_entries.key?(key)
        lines.concat(old_entry && new_entry ? changed_pair(old_entry, new_entry) : [old_entry && "-#{old_entry}", new_entry && "+#{new_entry}"].compact)
      end
      lines
    end

    # The entries of a Hash literal as written by `inspect`, keyed by the
    # key's text, or nil when the text is not one Hash literal.
    #: (String text) -> Hash[String, String]?
    def hash_entries(text)
      result = Prism.parse(text)
      body = result.success? ? result.value.statements.body : [] #: Array[Prism::Node]
      node = body.first
      return nil unless body.size == 1 && node.is_a?(Prism::HashNode)
      return nil unless node.elements.all?(Prism::AssocNode)

      assocs = node.elements #: Array[Prism::AssocNode]
      assocs.to_h { |assoc| [assoc.key.slice.delete_suffix(":"), assoc.value.slice] }
    end

    #: (String expected, String actual) -> Array[String]
    def column_lines(expected, actual)
      column = (0...[expected.length, actual.length].min).find { |index| expected[index] != actual[index] } || [expected.length, actual.length].min
      start = [column - WINDOW, 0].max
      lead = start.zero? ? "" : "..."
      window = ->(text) { "#{lead}#{text[start, (2 * WINDOW) + 1]}#{"..." if text.length > start + (2 * WINDOW) + 1}" }
      ["-#{window.call(expected)}", "+#{window.call(actual)}", "#{" " * (1 + lead.length + column - start)}^ column #{column + 1}"]
    end

    #: (Array[String] lines) -> String
    def finish(lines)
      "#{lines.join("\n")}\n"
    end
  end
end
