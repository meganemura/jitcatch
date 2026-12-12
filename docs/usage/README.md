# Commands and options

[jitcatch](../../README.md)

## Usage

A coding agent reviewing a change writes tests for that diff. A test that only describes the new behavior fails on the parent and is not evidence of a regression. A test the parent already passes, and that fails on the change, shows a claim the old code satisfied and the new code does not. jitcatch runs the tests on both revisions, drops flakes and a few other non-signals, and prints what is left.

The method follows Meta's catching JiT tests ([Harden and Catch](https://arxiv.org/abs/2504.16472); [Just-in-Time Catching Test Generation at Meta](https://arxiv.org/abs/2601.22832)).

Ruby 3.3 or newer. No gems. `minitest` and `prism` ship with Ruby. `jitcatch --version` (or `-v`) prints `jitcatch 0.2.1`, followed by the commit, as in `jitcatch 0.2.1 (1fbcd18)`, when jitcatch runs from its own git checkout, as a gem installed from git does, and `--help` prints the commands. RSpec candidates need `rspec-core` where they run: in the project's bundle, or installed for that Ruby when the project has no `Gemfile`. `BASE` is the parent revision and `HEAD` is the change. Each must resolve to a commit. Uncommitted files are not in the diff.

You write the candidate files in a scratch directory. A Minitest file starts with `require "minitest/autorun"`, then requires the library the way the repository loads it. An RSpec file is named `*_spec.rb` and starts with `require "spec_helper"` or `require "rails_helper"`, as the project's own specs do. jitcatch runs those files. You judge each `reported` row against the intent and the diff. The intent in the brief is the commit messages from `BASE` to `HEAD`, without the trailer lines git parses at the end of each message (such as `Co-Authored-By:`). likely-regression means the behavior changed and the intent does not ask for that change. intended means the intent asks for it. unclear means the intent is not enough to tell.

`examples/fixtures/shop` is a cart priced in integer cents. A 10% volume discount applies once the subtotal reaches 10000 cents. Tax is 8%, rounded half up. The existing tests never check exactly 10000 cents. `ruby script/setup_shop` writes a git history at `examples/shop` (that directory is gitignored):

| Revision | What it contains |
| --- | --- |
| `base` | The initial cart. |
| `regression` | Adds a SAVE5 coupon and changes the threshold comparison from `<` to `<=`. The message mentions only the coupon. |
| `intended` | Lowers the threshold to 5000 cents. The message says that change is intentional. |

```sh
ruby script/setup_shop
bin/jitcatch context --repo examples/shop base regression
bin/jitcatch run --repo examples/shop base regression examples/runs/regression/tests
```

`context` prints the intent, then one block per changed method. From that run:

```
intent:
  Add SAVE5 coupon (500 cents off before tax).
  Apply the coupon with Cart#apply_coupon. SAVE5 subtracts 500 cents
  from the taxable amount before tax. Unknown codes raise
  Shop::UnknownCoupon.
```

`m05` is the threshold method:

```
  [m05] modified Shop::Cart#volume_discount_cents lib/shop/cart.rb:50-54 signature=same visibility=public
    callsites: lib/shop/cart.rb:57 Shop::Cart#taxable_cents
    reachable_from: Shop::Cart#tax_cents, Shop::Cart#taxable_cents, Shop::Cart#total_cents
    tests: test/test_cart.rb grep
    old:
      def volume_discount_cents
        return 0 if subtotal_cents < VOLUME_THRESHOLD_CENTS

        Money.percent(subtotal_cents, VOLUME_PERCENT)
      end
    new:
      def volume_discount_cents
        return 0 if subtotal_cents <= VOLUME_THRESHOLD_CENTS

        Money.percent(subtotal_cents, VOLUME_PERCENT)
      end
```

`run` keeps two tests. The full text is `examples/runs/regression/run.txt`.

```
counts generated=13 no_signal=8 fail_on_base=3 candidates=2 flaky=0 discarded=0 reported=2
assess:
  c01 ThresholdTotalTest#test_at_threshold_total_includes_the_volume_discount base=pass head=fail m05 assertion,related:guess,report,touches:unchanged_caller
    related guess: Shop::Cart#volume_discount_cents (m05), ranked first of 3: Shop::Cart#coupon_discount_cents (m02), Shop::Cart#taxable_cents (m04), Shop::Cart#volume_discount_cents (m05)
    Expected: 9720
    Actual: 10800
  c02 VolumeBoundaryTest#test_threshold_is_inclusive base=pass head=fail m05 assertion,report,touches:changed_method
    Expected: 1000
    Actual: 0
```

Both reported rows are likely regressions. At exactly 10000 cents the discount is 1000 and the taxed total after the discount is 9720. Head returns 0 and 10800, which is the taxed total with no discount. The intent only adds the coupon. The three SAVE5 tests fail on base, because `apply_coupon` and `Shop::UnknownCoupon` are not there yet, so they are not candidates.

The other history is an intended change. The constant moves, and the method body does not, so `context` lists the method as `affected`.

```sh
bin/jitcatch context --repo examples/shop base intended
bin/jitcatch run --repo examples/shop base intended examples/runs/intended/tests
```

```
constants:
  [k01] modified Shop::Cart::VOLUME_THRESHOLD_CENTS lib/shop/cart.rb:7
    old: VOLUME_THRESHOLD_CENTS = 10_000
    new: VOLUME_THRESHOLD_CENTS = 5_000
    read_by: m01
methods:
  [m01] affected Shop::Cart#volume_discount_cents lib/shop/cart.rb:30-34 signature=same visibility=public via=k01
```

```
counts generated=9 no_signal=6 fail_on_base=1 candidates=2 flaky=0 discarded=0 reported=2
assess:
  c01 ThresholdTest#test_between_old_and_new_threshold_total_had_no_discount base=pass head=fail m01 assertion,report,touches:unchanged_caller
    Expected: 8100
    Actual: 7290
  c02 ThresholdTest#test_five_thousand_had_no_discount base=pass head=fail m01 assertion,report,touches:changed_method
    Expected: 0
    Actual: 500
```

The full text is `examples/runs/intended/context.txt` and `examples/runs/intended/run.txt`. Both reported rows are intended: the message says orders of 5000 cents or more get 10% off. A test that states the new rule directly fails on base and is not a candidate. That pass-on-base / fail-on-head result has the same shape as the regression run. The commit message is what distinguishes them.

Delete the scratch directory when you are done. Keep a test in the project's suite only when you mean to promote it. A likely-regression test belongs there after the bug is fixed. An intended-change test states the old behavior.

Characterization tests from branchout can be candidates, as Minitest files or as RSpec specs (`--format rspec`). Emit them on a checkout of the base revision with `--require-by-name`, so that each side loads its own worktree's code. A test emitted without it keeps a `require_relative` or an absolute path. That is fine when the path resolves inside the worktree, as for a test emitted under `.jitcatch/` of the checkout. When it points outside the worktree, both sides load the same file and every row is `no_signal`.

On another repository, pass `--repo` when that repository is not the working directory:

```sh
jitcatch context --repo DIR BASE HEAD
jitcatch run --repo DIR BASE HEAD TESTS_DIR
```

### A gem in a directory of a larger repository

When the gem sits in a directory of the repository, such as `ruby/` with its own `lib/`, `Gemfile`, and `Gemfile.lock`, run jitcatch from that directory:

```sh
cd ruby
jitcatch run BASE HEAD catch
```

Each candidate, the bundle check, `--setup`, and each `rerun:` line then run in `ruby/` of each checkout. `-Ilib` is `ruby/lib`, `BUNDLE_GEMFILE` is `ruby/Gemfile`, and the Bundler settings are read from `ruby/.bundle/config`. `TESTS_DIR` and the rerun line are named from `ruby/`, so the rerun line runs from where you ran jitcatch. `--repo ruby` from the repository root is the same run. The report says so under `head`:

```text
head 6af3acfb1a733406d202eaed737b7dabfbece7fa
directory ruby (candidates, the bundle check, and each rerun line run here; file paths are from the repository root)
```

The diff, the changed methods, and the backtrace frames keep their paths from the repository root (`ruby/lib/shelf.rb`), as git names them. `context` reads the locked gems from `ruby/Gemfile.lock`. The Rails parts of `context` (routes, models, controllers, and `readers:`) and the scripts under `exe/` and `bin/` are read only at the repository root.

### Options

| Flag | Commands | Effect |
| --- | --- | --- |
| `--json` | `context`, `run`, `assess` | Print the same document as JSON. |
| `--repo DIR` | `context`, `run` | Git repository to read, or a directory inside it to run from (see above). The default is the working directory. |
| `--all-readers` | `context` | Print every row under `readers:`, not the 10 that score highest. |
| `--coverage FILE` | `context` | Replace the grep of existing tests with this file. The JSON has `"format": "jitcatch-coverage-v1"` and a `tests` array. See `examples/coverage/jitcatch-coverage-v1.sample.json`. |
| `--reruns N` | `run` | Extra runs on head after a pass-on-base / fail-on-head result. The default is 2. `0` skips the flake check. |
| `--timeout SEC` | `run` | Seconds before a test file is killed. The default is 60 when head has `config/application.rb`, since a Rails app boots and loads `db/schema.rb` in each new checkout, and 10 otherwise. The minimum is 1. |
| `--workers N` | `run` | Test files that run at the same time, each worker in its own base and head worktrees. The default is 1. Each worker runs two Ruby processes at once, so more workers help only while CPUs are idle. The report is the same for every N. |
| `--number-database-url` | `run` | Adds each checkout's `TEST_ENV_NUMBER` to the database name in the `DATABASE_URL` that `--env` passes, so base and head get databases of their own (see Rails apps). It needs `--env DATABASE_URL`. |
| `--setup CMD` | `run` | Runs `CMD` with `/bin/sh` once in each checkout before the candidates, with that side's `TEST_ENV_NUMBER`, `DATABASE_URL`, the variables `--env` passes, and `RAILS_ENV=test` unless `--env` passes another, as `--setup 'bin/rails db:create db:schema:load'` does to load each side's schema into its own test database. A failed command exits 3. |
| `--setup-timeout SEC` | `run` | Seconds before `--setup` and the bundle check are killed in a checkout. Without it they take `--timeout`. A schema load on a busy machine can take longer than a test file should. The minimum is 1. |
| `--serial` | `run` | Runs one Ruby process at a time: a file's base run, then its head run. For candidates that write a fixed path outside the worktree or listen on a fixed port. It takes no `--workers` above 1. `run` also runs this way, with a `warning:`, when base and head of a Rails app share one test database (see Rails apps). The text report prints `serial` and `--json` records `"serial": true`. |
| `--env NAME` | `run` | Pass this variable from your environment to the test processes. Repeat it for more names. The run records the names, not the values, and lists a name that is not set on an `env_unset` line, a note that the run went without it, so the code used its own default. It takes a name only: `--env DB_PORT=55801` stops with the shell form to use, `export DB_PORT=<value>` and then `--env DB_PORT`, because each rerun line reads the value from your shell. |

| Command | Arguments |
| --- | --- |
| `jitcatch context` | `BASE HEAD` |
| `jitcatch run` | `BASE HEAD TESTS_DIR` |
| `jitcatch assess` | `RUN.json`, the file written by `run --json` |

To review the first commit, pass `ROOT^` as `BASE`. The parent of a root commit is read as the empty tree.

When `BASE` is not an ancestor of `HEAD`, the diff also undoes the commits only `BASE` has. `context` and `run` then print a `warning:` line under `head` that counts those commits and names the merge base to pass as `BASE` instead. When the two resolve to the same commit, the `warning:` line says so.

`assess` reprints the run's warnings, the counts, and the candidate rows. It applies the same rules as `run`. A row shows the first line of the failure, or the expected and actual lines of a Minitest diff. When one of those is longer than 100 characters, the row shows the Hash entries or the Array elements that differ, or a window around the first column that differs with a `^ column N` marker. The marker shows only when the added line replaces the removed one: two lines from different places of the diff are each cut to 61 characters. A failed `assert_raises(X)` also shows Minitest's `Class:` and `Message:` lines, which name the error that came instead. RSpec's `be` and `equal` show their `expected` and `got` lines, and an rspec-mocks failure on unexpected arguments shows the call and its `expected:` and `got:` lines, under `assess:` and under a `fail_on_base` row's `base:` alike. An error row that was raised from another error adds that error's class and message, as `cause: KeyError: key not found`. RSpec prints the cause itself. Minitest does not, so jitcatch loads `lib/jitcatch/minitest_report.rb` into each Minitest candidate's process with `-r`, which adds the cause to Minitest's error text; the `rerun:` line does not load it. A row line longer than 300 characters, such as a whole frozen Array in a `FrozenError`, keeps its first and last 150 characters around `... (+N characters; the whole message is in --json) ...`, since the end of an error a matcher got often holds what differs after a long path. When that line is the first of a message with RSpec's `Diff:` under it, as `have_attributes` prints the record and both attribute Hashes on one line, the row adds the diff's removed and added lines (at most 8), such as `-:state => "pending",` and `+:state => "draft",`. `--json` keeps the whole message.

```sh
bin/jitcatch run --json --repo examples/shop --reruns 2 --timeout 10 base regression examples/runs/regression/tests > run.json
bin/jitcatch assess run.json
bin/jitcatch assess --json run.json
```

| Exit | Meaning |
| --- | --- |
| 0 | The command finished. A run that found candidates still exits 0. |
| 1 | Usage error. |
| 2 | Git error. |
| 3 | `run` tested nothing: a side failed its setup check, no candidate file loaded on either side, or every row timed out, or found no database or no table, on a side. |

### Which methods did a test call?

Ruby's line coverage counts a `def` when the file loads. To count calls, start with `Coverage.start(methods: true)` and pass `Coverage.result` to `JitCatch::CoverageFile.method_lines`. It returns the definition lines of methods that ran, grouped by path relative to the current directory or the directory you pass as `root:`.

In the example shop on the `regression` branch, save this as `collect.rb`. Start a fresh Ruby process for one test and load the collector before Minitest so its exit hook runs after the test.

```ruby
require "coverage"
Coverage.start(methods: true)
at_exit do
  result = Coverage.result
  require "jitcatch"
  lines = JitCatch::CoverageFile.method_lines(result)
  test = { id: "TestCart#test_volume_discount_above_threshold", file: "test/test_cart.rb", lines: lines }
  File.write("hits.json", JSON.generate(format: "jitcatch-coverage-v1", tests: [test]))
end
```

```sh
ruby -r./collect.rb test/test_cart.rb -n test_volume_discount_above_threshold
jitcatch context --coverage hits.json base regression
```

The measurement includes setup and teardown in that process. To collect several tests, combine their entries in the `tests` array. The v1 file stores line numbers, so it cannot distinguish two definitions on the same line. Ruby's method counters omit generated accessors such as `attr_reader`.

### Results

| Bucket | Meaning |
| --- | --- |
| `no_signal` | Passed on base and on head. |
| `fail_on_base` | The parent did not satisfy the test. Often the test only describes a new feature. The text report prints what base did under the row, as `base: error NoMethodError undefined method 'apply_coupon' for an instance of Shop::Cart`, and what head did on the next line: `head: pass` when the change makes the test pass, head's own failure, or `head: fail, the same as base`. |
| `flaky` | Passed on base, failed on head, then a rerun did not fail the same way. Dropped. |
| `discarded` | Passed on base and failed on head, then a rule removed it. Still listed under `assess:`. |
| `reported` | Passed on base and failed on head, and no rule removed it. Judge this row. |

`generated` counts test methods. `candidates` counts stable pass-on-base / fail-on-head tests before the discard rules. `reported` is what remains.

A tag is a hint, not the judgment. `touches:changed_method` means the test names a method the diff changed. `Owner.new` names the `initialize` of that owner alone (`Mismatch.new` is not `Spec#initialize`), and a changed constructor is the related method only when the test names no other changed method and goes through no changed method's caller. `touches:changed_constant` means it names a constant the diff changed. `touches:changed_dependency` means the error came from inside a gem whose locked version changed. An error that starts inside any gem does not get `touches:changed_method`. `touches:unchanged_caller` means the test goes through an entry point the diff did not edit, and that entry point reaches a changed method. `discard:signature_change`, `discard:load_error`, `discard:timeout`, `discard:no_database`, and `discard:no_table` name the rule that removed a candidate. `discard:signature_change` applies only when the test itself makes the call that a removed method or a new signature broke, or calls `new` of a `Data` or `Struct` class whose members the diff changed, as `Record.new(...)` failing with `missing keyword: :media`. Such a row is not a finding, and its next line says what changed: `candidate is out of date with head: CatalogService::Record (k07) changed its definition; update the call at ../cand/stale_spec.rb:5 to head's code, or drop the test`. `out_of_date` in `--json` holds its `id`, `name`, `change` (`removed`, `parameters`, or `definition`), and `call`. When unchanged code makes it, such as `class B < A` still calling the `A#helper` that head removed, the row is reported with `caller:unchanged:lib/b.rb:5`, the line of that call (`caller:changed:` for a line the diff wrote or a line in a changed method; `changed_lines` in `--json` lists the head lines each file's hunks wrote). The related id (`m05`, or `-` when there is none) is the downstream changed method when several changed methods sit on the path. When the failure's backtrace runs through changed methods, it is the innermost of them, and that pick is not a guess: the outer frames only called it. A frame's line is read as a line of head, so it never hits the method that held that line on base. `related:guess` means the evidence that picked the id points at more than one changed method, as when the test names only an unchanged caller that reaches several; the row's next line names them all with their ids, as `related guess: Shop::Cart#volume_discount_cents (m05), ranked first of 3: Shop::Cart#coupon_discount_cents (m02), Shop::Cart#taxable_cents (m04), Shop::Cart#volume_discount_cents (m05)`, and `method_ids` holds them in `--json`. The pick prefers a method that existed on base over one the diff added, except over an edit that only adds a call to an added method (`forwards_to_added` in `--json`), as `net - volume` becoming `net - volume - coupon(n)` does: the new value comes from the added method. Among methods the test reaches only through an unchanged caller, the pick is the one the most calls below the entry point the test names, so a request spec that reaches `LoansController#officer` one call down and `Borrower#approved_cents` five calls down picks `Borrower#approved_cents`; `caller_depths` in `--json` holds those counts. A test that starts a changed script picks the script's `exe/tool <main>` ahead of the changed methods that code calls: every start runs it, and each method below it runs only for the command that picks it, so a test of `quint_driver bogus` whose usage text changed reads `related guess: exe/quint_driver <main> (m01), ranked first of 3: exe/quint_driver <main> (m01), QuintDriver::Spec#outline (m10), QuintDriver::Targets.report (m14)`. On a row where head stopped raising the error the test expects (`X expected but nothing was raised.`), the pool leaves out an edit that only changes the arguments of a `raise` (`edits_only_raise` in `--json`): that method sits below every caller, but head no longer reaches it, and the cause is usually in the code that called it. When only the id would order the best two, the row names no pick: the line reads `related guess: none; the test reaches 7 changed methods equally and no frame of head's failure is in one: Book#apply_catalog_record (m02), LoanRules.for (m03), ...`, and it ends with a next step: find what makes head's value in those methods, or in a changed file that holds no method, such as a view, from the `git diff --stat BASE HEAD` it prints. The row shows `-` in place of the id, and `method_id` is `null`. Such a row gets `touches:changed_method` when the test names any method of `method_ids`, not only the one with the lowest id. `message_varies` means head failed the same way on each rerun with a message that moved, and base passed on each rerun; compare a field the test controls rather than the whole record. `related:dynamic` means no changed method is related, but the test calls a method from `dynamic_callers:`; the row's next line says so, as in `related: none, Emit.looked_up sends render to a receiver the source does not name`.

---

[Japanese](README.ja.md)
