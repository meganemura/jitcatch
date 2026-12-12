# jitcatch

jitcatch keeps the Ruby tests that pass on the parent of a change and fail on the change, and names the changed method each one reaches.

- [Commands and options](docs/usage/README.md)
- [Filtering and Rails integration](docs/filtering/README.md)

## Quick start in your Rails app

You need Ruby 3.3 or newer, git, and an app whose specs run with RSpec (`rspec-rails`). Run each step from the app's root.

### 1. Add the gem

Add jitcatch to the `:development, :test` group of the app's `Gemfile`, then run `bundle install`. jitcatch has no runtime dependency, so it adds no other gem to the bundle.

<!-- rails:gemfile -->
```ruby
group :development, :test do
  gem "jitcatch", require: false
end
```

SQLite at the Rails default path needs no setup. When the test database is PostgreSQL or MySQL under one name, jitcatch finds that base and head would share it and runs one process at a time, with a `warning:` that names the line to change in `config/database.yml` to run them at once, as [Rails apps](docs/filtering/README.md#rails-apps) shows.

### 2. Pick a commit

A good first target is a recent commit that changed a model method with a few branches and an existing spec. List the last commits that changed a model:

<!-- rails:pick -->
```sh
git log --oneline -n 5 -- app/models
```

### 3. Write one spec and run jitcatch

Write one spec that states what the method did before that commit. Put it in `tmp/jitcatch`, which git ignores, start it with `require "rails_helper"`, and use the app's factories as its own specs do. Then run jitcatch on the commit. Replace `Loan`, `approve`, the expected result, and `c3ef899` with your model, its method, what the method returned before the commit, and the commit you picked.

<!-- rails:script -->
```sh
mkdir -p tmp/jitcatch
cat > tmp/jitcatch/loan_approve_spec.rb <<'RUBY'
require "rails_helper"

RSpec.describe Loan, type: :model do
  it "lets a clerk approve a loan of 10000 cents" do
    loan = create(:loan, amount_cents: 10_000)
    expect(loan.approve(name: "Grace", senior: false)).to eq(:approved)
  end
end
RUBY
bundle exec jitcatch run c3ef899~1 c3ef899 tmp/jitcatch
```

## What you will see

This output is from a small sample app: Rails 8.1 with FactoryBot and SQLite, where `Loan#approve` asks a senior officer to approve a large loan. `git log` lists two commits:

<!-- rails:pick-output -->
```
c3ef899 Ask a senior officer from 10000 cents.
e994a60 Characterize Loan#approve.
```

The last commit asks a senior officer from 10000 cents, where it used to ask only above 10000. jitcatch prints this:

<!-- rails:output -->
```
jitcatch run
version 0.2.1
base e994a60bff5a85b3bcc92960dd251d598b15835a
head c3ef8997c50fc389a24ec4aa3f79caca2d6437b9
reruns 2
timeout_s 60
bundle base ok
bundle head ok
tests:
  t01 reported Loan lets a clerk approve a loan of 10000 cents loan_approve_spec.rb:4 m01
counts generated=1 no_signal=0 fail_on_base=0 candidates=1 flaky=0 discarded=0 reported=1
assess:
  c01 Loan lets a clerk approve a loan of 10000 cents base=pass head=fail m01 assertion,report,touches:changed_method
    expected: :approved
    got: :needs_senior
    rerun: bundle exec rspec -I. -r jitcatch/rspec tmp/jitcatch/loan_approve_spec.rb:4
```

The spec passed on the parent and fails on the commit, so it is `reported`: the commit changed what the old code did. `expected:` is the old result and `got:` is the new one. `m01` is the changed method the spec reaches, `Loan#approve`. Next, read the commit message. This one asks for the change, so the row is intended. Without that sentence, the row would be a likely regression. Run the `rerun:` line to see the failure again, and run `bundle exec jitcatch context c3ef899~1 c3ef899` to see the old and new source of each changed method. A spec that fails on the parent too describes the new behavior, so it is `fail_on_base` and is not evidence. jitcatch boots the app in a new checkout of each side and waits up to 60 seconds for each spec file there. When a row times out, its `hint:` line says what to pass or raise.

## Try it without an app

You need Ruby 3.3 or newer and git.

```sh
gem install jitcatch
```

Paste this into a shell in an empty folder. It makes a git repository with two commits. The second commit means to waive the fee on an empty order, and it also stops shipping an order of exactly 50 for free. Then it writes three candidate tests and runs jitcatch.

<!-- quickstart:script -->
```sh
mkdir jitcatch-demo && cd jitcatch-demo && git init -q

mkdir lib && cat > lib/shipping.rb <<'RUBY'
module Shipping
  # Orders of 50 dollars or more ship free.
  def self.fee(total)
    total >= 50 ? 0 : 5
  end
end
RUBY
git add . && git commit -qm "Add the shipping fee" && git tag base

cat > lib/shipping.rb <<'RUBY'
module Shipping
  # Orders of 50 dollars or more ship free.
  def self.fee(total)
    return 0 if total.zero?

    total > 50 ? 0 : 5
  end
end
RUBY
git commit -qam "Charge no fee on an empty order"

mkdir candidates && cat > candidates/shipping_test.rb <<'RUBY'
require "minitest/autorun"
require "shipping"

class ShippingTest < Minitest::Test
  def test_fifty_ships_free
    assert_equal 0, Shipping.fee(50)
  end

  def test_empty_order_has_no_fee
    assert_equal 0, Shipping.fee(0)
  end

  def test_small_order_pays_five
    assert_equal 5, Shipping.fee(10)
  end
end
RUBY

jitcatch run base HEAD candidates
```

jitcatch prints this. The two commit ids are your own.

<!-- quickstart:output -->
```
jitcatch run
version 0.2.1
base 81b05b22f14f2b5a1e580c048856a5e9d9b25b85
head 7c53dd7485d4c994d97bddd3cb7bd5481a337b61
reruns 2
timeout_s 10
tests:
  t01 fail_on_base ShippingTest#test_empty_order_has_no_fee shipping_test.rb
    base: fail Minitest::Assertion Expected: 0
      Actual: 5
    head: pass
  t02 reported ShippingTest#test_fifty_ships_free shipping_test.rb m01
  t03 no_signal ShippingTest#test_small_order_pays_five shipping_test.rb
counts generated=3 no_signal=1 fail_on_base=1 candidates=1 flaky=0 discarded=0 reported=1
assess:
  c01 ShippingTest#test_fifty_ships_free base=pass head=fail m01 assertion,report,touches:changed_method
    Expected: 0
    Actual: 5
    rerun: ruby -Ilib -I. candidates/shipping_test.rb -n ShippingTest#test_fifty_ships_free
```

`test_fifty_ships_free` passed on the parent and fails on the change, so it is `reported`: the change broke a claim the old code met. `test_empty_order_has_no_fee` describes the new behavior and fails on the parent, so it is `fail_on_base` and is not evidence. `test_small_order_pays_five` passes on both sides. The commit message asks only for the empty-order rule, so the reported row is a likely regression. Run the `rerun:` line to see the failure again, and fix the comparison or change the intent.

`m01` is the changed method the reported test reaches. `jitcatch context base HEAD` prints the intent and one block for each changed method, with its old and new source:

<!-- quickstart:context -->
```
methods:
  [m01] modified Shipping.fee lib/shipping.rb:3-7 signature=same visibility=public
    callsites: (none)
    tests: (none)
    old:
      def self.fee(total)
        total >= 50 ? 0 : 5
      end
    new:
      def self.fee(total)
        return 0 if total.zero?
      
        total > 50 ? 0 : 5
      end
```

## Install

`gem install jitcatch` installs the `jitcatch` command. In an app with a `Gemfile`, add the gem to the `:development, :test` group instead, as the [Quick start](#quick-start-in-your-rails-app) shows, and run `bundle exec jitcatch`. It has no runtime dependency. A checkout of this repository works too: put its `bin` directory on `PATH`.

Install the skill with the [`skills`](https://github.com/vercel-labs/skills) CLI (Node.js 22.20 or newer). This repository is private, so the command needs GitHub access through a Git credential, the GitHub CLI, or SSH.

```sh
npx skills add meganemura/jitcatch
```

Select this skill, install it globally, or target one agent:

```sh
npx skills add meganemura/jitcatch --skill jitcatch
npx skills add meganemura/jitcatch -g
npx skills add meganemura/jitcatch -a cursor
npx skills add meganemura/jitcatch -a claude-code
```

Add `-y` to skip prompts. The skill runs the `jitcatch` command, so install the gem as well.

Without the CLI, copy or symlink `skills/jitcatch` into the agent's skills directory, for example `.agents/skills/`, `.claude/skills/`, or `.cursor/skills/`.

**jitcatch 0.3.0 and later** bundle the skill and offer [Rails Hyperdrive](https://github.com/rails-hyperdrive/rails-hyperdrive) companion installation. For Rails apps bundling jitcatch, `bin/rails hyperdrive:init` installs it to `.claude/skills/jitcatch/SKILL.md`.

## Limits

- A call site counts only when the source names its receiver's class: a call on `self` (or with no receiver), on a constant (`Cart.build`), on `self.class`, on `new` of one of those, on an instance variable that the class assigns only from one `Const.new`, or on a local variable that every assignment in its method sets from the same `Const.new` (`repo = Repo.new; repo.read`). A value the source does not type goes to the class Rails names it after, when that class defines the method: a parameter or a block parameter (`loan.approve` in `Gate#check(loan)`), a local that no assignment sets from a `Const.new`, and an instance variable that none sets (`@loan = loan`), all as a `Loan`. A reader that `belongs_to :borrower` or `has_one :borrower` declares reads a `Borrower`, or the class its `class_name:` string names, so `borrower.approved_cents` inside `Loan#approve` calls `Borrower#approved_cents`; a polymorphic one reads no class. A name that disagrees with a `Const.new` the method or class assigns to it names no class. A call on what a method of the same class returns, as in `emitter_for(format).render`, goes to each constant that method can return, when it returns only constants and nil (through `case`, `if`, and the ternary). A call on a local assigned two different constants, on a name that names no class, or on any other return value makes no edge, so `reachable_from` can miss a caller. Such a call is listed under `dynamic_callers:` of each changed method whose name, or the name of a method in its `reachable_from`, it sends, as `Emit.looked_up (render)`. An instance method of a class whose name ends in `Controller` is left out of those names, since the router calls a controller action and no code in the app sends its name, so `cipher.update` is not listed when `ThingsController#update` reaches the change. A call on a local that holds only a block is left out too: a `&block` parameter, or a local that every assignment in its method sets to `-> {}`, `lambda {}`, `proc {}`, or `Proc.new {}`. Its `call` or `.()` runs that block, never a method of the repository. A `call` on a parameter, such as `job.call` in `def sync(job)`, is still listed. A call on `self` that its class does not define goes to the one indexed method of that name, for a method from a module or a superclass. From an instance method, only an instance method counts. A name the class declares with `attr_reader`, `attr_writer`, or `attr_accessor` goes to that reader or writer. `Const.new`, and `new` called with no receiver in a class method, also goes to that class's `initialize`, or to the nearest one up its superclass chain, so the callers of `Runner.new` reach `Runner#initialize` and what it calls. A superclass is looked up from outside the class it heads, as Ruby does, so `class Error < Error` inside `module Shop` names the outer `Error`. `reachable_from` keeps callers up to four calls away, and the hop from `new` into `initialize` is not one of the four. It keeps the eight nearest. `reached_by` in `--json` holds every caller at any depth, with no cap (`caller_depths` maps each to the fewest calls between them), and `run` reads it for the mentions and the related id, so a test that enters high, such as a request spec through a controller and a service or a CLI test that calls `CLI.start`, still names a changed method five or more calls down. Such a test reaches most changed methods, so its row is usually `related:guess` with that method in the list. `create`, `create!`, and `build` go there too when the class's superclass chain in the repository reaches `ActiveRecord::Base` (`class Post < ApplicationRecord`), since Active Record defines them to call `new`. On any other class they make no edge, since the code that defines them is not in the index. A class method of the same name up the chain takes the call instead.
- `define_method` and `class_eval` are not indexed. A definition with a receiver other than `def self.foo` is coarse.
- A rename is a deletion plus an addition (`git diff --no-renames`).
- Coverage is not collected. `--coverage` only reads the JSON you pass.
- The discard rules do not decide intended versus regression.
- If the candidate tests never state the old behavior, a regression in that gap stays at `reported` 0.
- A test of a new feature fails on base and is not a candidate.
- The related id can sit one step away from the line that caused the failure.
- A mention is a method call, a constant, or a symbol in that test method or in a method of the same file that it calls, directly or through other such methods. `Owner.new` mentions the `initialize` of the class whose name ends in `Owner`, and `mentions` lists it as the test writes it. `A::Owner.new` mentions only a class whose name ends in `A::Owner`, so it does not name `B::Owner#initialize`. A call in the changed constructor's `built_by:` mentions it the same way: `Loan.create!` on an Active Record model, or a FactoryBot call (`create(:loan)`, `build(:loan)`, `create_list(:loan, 2)`, `build_stubbed(:loan)`), which `mentions` lists as `create(:loan)` for a call that saves (`create`, `create_list`, `create_pair`) and as `build(:loan)` for one that does not. A file that defines its own method of that name calls that method, not FactoryBot, and `attributes_for` builds no object. A call sent to a class the test names, or to an instance the test builds with `.new`, is also listed with that class, as `Index.parse` or `Cart#total`. Among changed methods of one name, the related id is then the one on that class (or on a class whose name ends in it), unless none is, as for a method a superclass defines. A method name the test sends only to constants the repository does not define, as in `File.write(path, text)` or `Dir.mktmpdir`, is not a mention, so `File.write` does not name a changed method reached from `Emitter.write`. `emitter.send(:write)` sends `write` to `emitter`, so a test that writes both still mentions `write`. A `send`, `__send__`, or `public_send` with a literal name is read as a call of that name in the code too, so `send(:helper)` in a method reaches `helper`. Words in strings and comments are not mentions, except a method name passed as a plain string to `send`, `public_send`, `method`, or `respond_to?`, as in `send("total")`. A symbol that keys a Hash, as in `snap[:total]`, `snap.fetch(:total)`, or `{ total: 1 }`, is not a mention. A call to `message`, `full_message`, or `detailed_message` also mentions `to_s`, which an error class overrides to build its message. A string shaped like a relative path (`"exe/tool"`, `"../bin/x"`) that names a file of head, read from the repository root, from the candidate's directory, or as `File.expand_path` reads it next to the candidate, is a script the test may start in another process: the names in that file count as mentions too. A string that an assertion or a matcher compares directly, as `assert_includes error.backtrace.first, "lib/tool/model.rb"` or `include("lib/x.rb")`, is expected text and names no script. A constant the file sets once reads as its value, so a test that writes `L.value_text` after `L = Engine::ClaimLine` mentions `Engine::ClaimLine.value_text`, and one that reads `BIN = File.expand_path("../bin/tool", __dir__)` names the script `bin/tool`. A constant that an assertion or a matcher compares directly, as `assert_includes error.backtrace.first, MODEL`, is expected text, as the string written in place is. A read finds its constant as Ruby does, in the class and module bodies around it, so `Error = Parser::Error` in `Reader` leaves `Writer`'s own `Error` alone, and `X::Item` after `X = Engine::Cart` names `Engine::Cart::Item`. A constant the file sets twice, or also defines as a class or a module, names only itself. This holds in library files too, so a call through such a constant in the library is a call of the constant it holds. A helper in another file is not read.
- Files run one at a time unless you pass `--workers`. The base run and the head run of one file run at the same time, each in its own worktree, so a test that writes a fixed path outside the worktree or listens on a fixed port can collide with its other side, and with other files under `--workers`. Pass `--serial` for such files. The repository's existing suite is not run. The repository has to be able to add worktrees.
- An assertion backtrace usually stops in the test, so a library line is found from names the test mentions.
- An RSpec example's mentions come from its own block, the `let`, `subject`, and hook blocks of the groups around it, those groups' arguments, and the same-file helpers they call. A group described as `"#total"` or `".build"` names that method, and `described_class.new` names `Owner.new`. `described_class.parse` is listed as `Owner.parse`. A `let(:result)` or `subject(:result)` name is the spec's own helper, so neither it nor a bare `result` call mentions a changed method `result`. When its block builds one class, as `let(:cart) { Cart.new }` does, `cart.total` is listed as `Cart#total`. An implicit `subject`, a shared example group, and a helper in `spec/support` are not read; an example from a shared group defined in another file reads the whole candidate file.
- Base and head of a Rails app on a database server share one test database unless `config/database.yml` names it with `TEST_ENV_NUMBER` on both revisions; `run` then runs one process at a time (see Rails apps). It cannot tell when `database.yml` reads only in the booted app. MySQL was not run; its shared name was tested only through Active Record's reading of `database.yml`. The suite tests only the shape of a Rails project; the Rails recipe was measured on a Rails 8.1 app with PostgreSQL 16 and SQLite.
- An RSpec error outside every example, such as in an `after(:suite)` hook, is reported only when no example ran.

## Development

```sh
ruby -Ilib test/run.rb
```

The engine tests build temporary git repositories and cover context, execution, flakes, timeouts, and signature-change discards. `test/jitcatch/test_shop_demo.rb` rebuilds the shop fixture and compares `context` and `run` with `examples/runs/*/context.txt` and `run.txt`, byte for byte.

The gem ships RBS signatures in `sig/generated/`, written from the rbs-inline comments in `lib/`. On Ruby 3.4 or newer, these commands write them again and check `lib/` with Steep:

```sh
bundle exec rbs-inline --output=sig/generated lib
bundle exec steep check
```

## License

MIT

---

[Japanese](README.ja.md)
