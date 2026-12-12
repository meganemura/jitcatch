# jitcatch

jitcatch は、親コミットでは成功し、変更後に失敗する Ruby のテストだけを残す。
変更されたメソッドのうち、各テストがどれを実行したかも示す。

- [コマンドとオプション](docs/usage/README.ja.md)
- [絞り込みの仕組みと Rails 連携](docs/filtering/README.ja.md)

## Rails アプリでのクイックスタート

Ruby 3.3 以降、git、そして spec を RSpec（`rspec-rails`）で走らせるアプリが要る。
以下の手順はすべてアプリのルートディレクトリで実行する。

### 1. gem を足す

アプリの `Gemfile` の `:development, :test` グループに jitcatch を足し、`bundle install` を走らせる。
jitcatch には実行時の依存がないので、bundle にほかの gem は増えない。

<!-- rails:gemfile -->
```ruby
group :development, :test do
  gem "jitcatch", require: false
end
```

Rails の既定の場所にある SQLite なら、準備は要らない。
テスト用データベースが 1 つの名前の PostgreSQL や MySQL なら、jitcatch は base と head がそれを共有すると見つけ、プロセスを 1 つずつ動かす。
そのとき `warning:` が、両側を同時に動かすために `config/database.yml` のどこを変えるかを示す。
詳しくは [Rails アプリ](docs/filtering/README.ja.md#rails-アプリ) を参照。

### 2. コミットを選ぶ

最初の対象には、分岐がいくつかあり既存の spec もあるモデルのメソッドを変えた、最近のコミットが向いている。
モデルを変えた最近のコミットを並べる。

<!-- rails:pick -->
```sh
git log --oneline -n 5 -- app/models
```

### 3. spec を 1 つ書いて jitcatch を走らせる

そのコミットの前にメソッドが何をしていたかを述べる spec を 1 つ書く。
置き場所は git が無視する `tmp/jitcatch` にし、`require "rails_helper"` で始め、アプリ自身の spec と同じようにファクトリを使う。
そのあと、そのコミットに対して jitcatch を走らせる。
`Loan`、`approve`、期待する結果、`c3ef899` は、自分のモデル、そのメソッド、コミットの前にメソッドが返していた値、選んだコミットに置き換える。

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

## 表示される内容

次の出力は小さなサンプルアプリでのものである。
FactoryBot と SQLite を使う Rails 8.1 アプリで、`Loan#approve` は大きな貸付の承認をシニアの担当者に求める。
`git log` は 2 つのコミットを並べる。

<!-- rails:pick-output -->
```
c3ef899 Ask a senior officer from 10000 cents.
e994a60 Characterize Loan#approve.
```

最後のコミットは、10000 セントを超えるときだけでなく、10000 セントちょうどからシニアの担当者を求めるようにした。
jitcatch は次を出す。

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

spec は親で通り、そのコミットで落ちるので、`reported` になる。
コミットが古いコードの振る舞いを変えたということである。
`expected:` は古い結果で、`got:` は新しい結果である。
`m01` は spec が届く変更されたメソッド、`Loan#approve` である。
次にコミットメッセージを読む。
このメッセージはその変更を求めているので、この行は意図どおりである。
その一文がなければ、回帰の疑いが強い。
`rerun:` の行を走らせると、その失敗をもう一度見られる。
`bundle exec jitcatch context c3ef899~1 c3ef899` を走らせると、変更されたメソッドごとに古いソースと新しいソースを見られる。
親でも落ちる spec は新しい振る舞いを書いたものなので、`fail_on_base` になり、証拠にはならない。
jitcatch は両側の新しいチェックアウトでアプリを起動し、そこで spec ファイルごとに最大 60 秒待つ。
行がタイムアウトしたら、その `hint:` の行が、何を渡すか何を上げるかを示す。

## アプリなしで試す

Ruby 3.3 以降と git が要る。

```sh
gem install jitcatch
```

空のフォルダで、次をシェルに貼り付ける。
2 つのコミットを持つ git リポジトリができる。
2 つ目のコミットは空の注文の送料をなくすためのものだが、ちょうど 50 の注文の送料無料もなくしてしまう。
そのあと候補のテストを 3 つ書き、jitcatch を走らせる。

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

jitcatch は次を出す。
2 つのコミット ID は手元のものになる。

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

`test_fifty_ships_free` は親で通り、変更で落ちるので、`reported` になる。
古いコードが満たしていた主張を、変更が壊したということである。
`test_empty_order_has_no_fee` は新しい振る舞いを書いたもので、親で落ちるので `fail_on_base` になり、証拠にはならない。
`test_small_order_pays_five` は両側で通る。
コミットメッセージが求めているのは空の注文の規則だけなので、報告された行は回帰の疑いが強い。
`rerun:` の行を走らせると、その失敗をもう一度見られる。
比較を直すか、意図のほうを変える。

`m01` は、報告されたテストが届く変更されたメソッドである。
`jitcatch context base HEAD` は意図を出し、変更されたメソッドごとに、古いソースと新しいソースを含むブロックを出す。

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

## インストール

`gem install jitcatch` で `jitcatch` コマンドが入る。
`Gemfile` のあるアプリでは、代わりに [クイックスタート](#rails-アプリでのクイックスタート) のとおり `:development, :test` グループに gem を足し、`bundle exec jitcatch` で走らせる。
実行時の依存はない。
このリポジトリのチェックアウトからも使える。
その場合は `bin` ディレクトリを `PATH` に置く。

スキルは [`skills`](https://github.com/vercel-labs/skills) CLI で入れる（Node.js 22.20 以降）。
このリポジトリは非公開なので、Git の認証情報、GitHub CLI、または SSH で GitHub にアクセスできる必要がある。

```sh
npx skills add meganemura/jitcatch
```

このスキルだけ、グローバル、または特定のエージェントへ入れる。

```sh
npx skills add meganemura/jitcatch --skill jitcatch
npx skills add meganemura/jitcatch -g
npx skills add meganemura/jitcatch -a cursor
npx skills add meganemura/jitcatch -a claude-code
```

確認を飛ばすときは `-y` を足す。
スキルは `jitcatch` コマンドを走らせるので、gem も入れておく。

CLI を使わない場合は、`skills/jitcatch` をエージェントの skills ディレクトリへコピーまたはシンボリックリンクする（例: `.agents/skills/`、`.claude/skills/`、`.cursor/skills/`）。

**jitcatch 0.3.0 以降**の gem はスキルを同梱し、[Rails Hyperdrive](https://github.com/rails-hyperdrive/rails-hyperdrive) の companion としての導入に対応する。
jitcatch を bundle している Rails アプリでは、`bin/rails hyperdrive:init` がスキルを `.claude/skills/jitcatch/SKILL.md` に入れる。

## 限界

- 呼び出しを数えるのは、レシーバのクラスがソースに書かれているときだけである。
  `self`（レシーバなしを含む）、定数（`Cart.build`）、`self.class`、それらの `new`、そしてクラスが一つの `Const.new` だけを代入するインスタンス変数がこれに当たる。
  メソッドの中のすべての代入が同じ `Const.new` であるローカル変数（`repo = Repo.new; repo.read`）もこれに当たる。
  ソースが型を決めない値は、Rails がその名前から決めるクラスがそのメソッドを定義していれば、そのクラスへの呼び出しになる。
  引数とブロック引数（`Gate#check(loan)` の中の `loan.approve`）、どの代入も `Const.new` でないローカル変数、そしてどの代入も `Const.new` でないインスタンス変数（`@loan = loan`）は、どれも `Loan` として読む。
  `belongs_to :borrower` や `has_one :borrower` が定義する読み出しは `Borrower` を返すものとして読み、`class_name:` に文字列があればそのクラスとして読む。
  そのため `Loan#approve` の中の `borrower.approved_cents` は `Borrower#approved_cents` を呼ぶ。
  polymorphic の関連はどのクラスとしても読まない。
  メソッドやクラスがその変数に代入する `Const.new` と名前が食い違うときは、どのクラスとしても読まない。
  同じクラスのメソッドが返す値への呼び出し（`emitter_for(format).render`）は、そのメソッドが定数と nil だけを返すとき（`case`、`if`、三項演算子を通して）、返しうる定数それぞれへ向かう。
  二つの違う定数を代入したローカル変数、どのクラスも指さない名前、それ以外の戻り値への呼び出しは辺にならないので、`reachable_from` が呼び出し元を落とすことがある。
  そうした呼び出しは、送る名前が変更メソッドの名前か、その `reachable_from` にあるメソッドの名前であれば、その変更メソッドの `dynamic_callers:` に `Emit.looked_up (render)` のように出る。
  ただし名前が `Controller` で終わるクラスのインスタンスメソッドの名前は除く。
  コントローラーのアクションはルーターが呼び、アプリのコードがその名前を送ることはないので、`ThingsController#update` が変更に届いても `cipher.update` は出ない。
  ブロックだけを持つローカル変数への呼び出しも出ない。
  `&block` の引数と、メソッドの中のすべての代入が `-> {}`、`lambda {}`、`proc {}`、`Proc.new {}` であるローカル変数がそれにあたる。
  その `call` や `.()` はそのブロックを動かすだけで、リポジトリのメソッドを呼ぶことはない。
  `def sync(job)` の中の `job.call` のような、引数への `call` は出る。
  クラスが定義していないメソッドを `self` に呼ぶと、その名前を持つ索引上ただ一つのメソッドへ向かう。
  モジュールやスーパークラスのメソッドのためである。
  インスタンスメソッドからはインスタンスメソッドだけが対象になる。
  `Const.new` と、クラスメソッドの中でレシーバなしに呼ぶ `new` は、そのクラスの `initialize` へも向かう。
  クラスが定義していなければ、スーパークラスをたどって最も近い `initialize` へ向かう。
  そのため `Runner.new` の呼び出し元は `Runner#initialize` とそこから呼ぶメソッドに届く。
  スーパークラスは Ruby と同じく、そのクラスの外から探す。
  そのため `module Shop` の中の `class Error < Error` は外側の `Error` を指す。
  `reachable_from` は 4 回の呼び出しまで呼び出し元をたどり、`new` から `initialize` へ入る一歩はその 4 回に数えない。
  残すのは近い順に 8 個までである。
  `--json` の `reached_by` は、深さも個数も限らず、すべての呼び出し元を持つ。
  `caller_depths` は、その呼び出し元それぞれから最も少ない呼び出しの回数を持つ。
  `run` は言及と関連 id にこちらを読むので、上から入るテストも、5 回以上の呼び出しの先にある変更メソッドを名指しできる。
  たとえばコントローラとサービスを通るリクエストスペックや、`CLI.start` を呼ぶ CLI のテストである。
  そうしたテストはたいていの変更メソッドに届くので、その行はふつう `related:guess` になり、そのメソッドが一覧に入る。
  `create`、`create!`、`build` も、リポジトリ内のスーパークラスの連なりが `ActiveRecord::Base` に届くクラス（`class Post < ApplicationRecord`）では同じく `initialize` へ向かう。
  Active Record はこれらを `new` を呼ぶメソッドとして定義しているからである。
  ほかのクラスでは、定義しているコードが索引にないので辺にならない。
  連なりの上に同じ名前のクラスメソッドがあれば、呼び出しはそちらへ向かう。
  クラスが `attr_reader`、`attr_writer`、`attr_accessor` で宣言した名前は、その読み書きのメソッドへの辺になる。
- `define_method` と `class_eval` は索引しない。
  `def self.foo` 以外のレシーバ付き定義は粗い。
- リネームは削除と追加に見える（`git diff --no-renames`）。
- カバレッジは集めない。
  `--coverage` は渡された JSON を読むだけである。
- 破棄ルールは、intended と regression を分けない。
- 候補テストが古い振る舞いを書いていなければ、その穴にある回帰は `reported` が 0 のままである。
- 新機能のテストは base で落ち、候補にならない。
- 関連 id は、失敗の原因の行から一段ずれていることがある。
- 言及は、そのテストメソッドと、それが直接または間接に呼ぶ同じファイルのメソッドの中にある、メソッド呼び出し、定数、シンボルである。
  `Owner.new` は、名前が `Owner` で終わるクラスの `initialize` への言及になり、`mentions` にはテストが書いたとおりに出る。
  `A::Owner.new` は、名前が `A::Owner` で終わるクラスだけを指すので、`B::Owner#initialize` を指さない。
  変更されたコンストラクタの `built_by:` にある呼び出しも同じく言及になる。
  Active Record のモデルへの `Loan.create!` や、FactoryBot の呼び出し（`create(:loan)`、`build(:loan)`、`create_list(:loan, 2)`、`build_stubbed(:loan)`）がこれに当たり、後者は `mentions` に、保存する呼び出し（`create`、`create_list`、`create_pair`）なら `create(:loan)`、保存しないものなら `build(:loan)` として出る。
  その名前のメソッドを自分で定義するファイルはそのメソッドを呼ぶので FactoryBot の呼び出しにならず、`attributes_for` はオブジェクトを作らない。
  テストが名前を書いたクラスか、`.new` で作ったそのインスタンスに送る呼び出しは、`Index.parse` や `Cart#total` のようにそのクラスと一緒にも出る。
  同じ名前の変更メソッドが複数あるとき、関連 id はそのクラス(または名前がそれで終わるクラス)のものになる。
  スーパークラスが定義するメソッドのように、そのクラスに該当するものがなければ、全部を残す。
  テストがリポジトリの定義しない定数にだけ送るメソッド名は、`File.write(path, text)` や `Dir.mktmpdir` のように、言及にならない。
  そのため `File.write` は、`Emitter.write` から届く変更メソッドを指さない。
  `emitter.send(:write)` は `emitter` に `write` を送るので、両方を書くテストは `write` に言及する。
  名前をリテラルで渡す `send`、`__send__`、`public_send` はコードの中でもその名前の呼び出しとして読むので、メソッドの中の `send(:helper)` は `helper` に届く。
  文字列とコメントの中の語は言及にならない。
  ただし、`send`、`public_send`、`method`、`respond_to?` に普通の文字列で渡したメソッド名は、`send("total")` のように言及になる。
  `snap[:total]`、`snap.fetch(:total)`、`{ total: 1 }` のようにハッシュのキーとして使ったシンボルは言及にならない。
  `message`、`full_message`、`detailed_message` の呼び出しは、`to_s` への言及にもなる。
  エラークラスは、メッセージを作るために `to_s` を上書きするからである。
  `"exe/tool"` や `"../bin/x"` のような相対パスの形の文字列が head のファイルを指すときは、テストが別のプロセスで起動するスクリプトとみなし、そのファイルの中の名前も言及になる。
  パスは、リポジトリの根から、候補のディレクトリから、または候補の隣で `File.expand_path` が読むとおりに読む。
  `assert_includes error.backtrace.first, "lib/tool/model.rb"` や `include("lib/x.rb")` のように、アサーションやマッチャーが直接比べる文字列は期待するテキストであり、スクリプトを指さない。
  ファイルが一度だけ代入する定数は、その値として読む。
  `L = Engine::ClaimLine` のあとの `L.value_text` は `Engine::ClaimLine.value_text` への言及になり、`BIN = File.expand_path("../bin/tool", __dir__)` を読むテストはスクリプト `bin/tool` を指す。
  `assert_includes error.backtrace.first, MODEL` のように、アサーションやマッチャーが直接比べる定数は、その文字列をじかに書いたときと同じく期待するテキストである。
  定数を読むところは、Ruby と同じく、それを囲むクラスとモジュールの本体から定数を探す。
  そのため `Reader` の中の `Error = Parser::Error` は `Writer` 自身の `Error` を変えず、`X = Engine::Cart` のあとの `X::Item` は `Engine::Cart::Item` を指す。
  二度代入する定数や、クラスかモジュールとしても定義する定数は、その定数自身だけを指す。
  ライブラリのファイルでも同じなので、ライブラリでそのような定数を通した呼び出しは、その定数が指す定数の呼び出しになる。
  別のファイルのヘルパーは読まない。
- `--workers` を渡さなければ、ファイルは 1 つずつ実行する。
  1 つのファイルの base 側と head 側は、それぞれの worktree で同時に走る。
  そのため、worktree の外の決まったパスに書くテストや、決まったポートで待ち受けるテストは、もう一方の側とぶつかることがある。
  `--workers` を渡すと、ほかのファイルともぶつかることがある。
  そのようなファイルには `--serial` を渡す。
  リポジトリの既存スイートは走らない。
  worktree を追加できる git リポジトリが要る。
- アサーションのバックトレースはテストの中で止まりがちなので、ライブラリの行はテストが言及した名前から探す。
- RSpec の example の言及は、その example のブロック、それを囲むグループの `let`、`subject`、フックのブロック、それらのグループの引数、そしてそれらが呼ぶ同じファイルのヘルパーから取る。
  `"#total"` や `".build"` と記述したグループは、そのメソッドを指す。
  `described_class.new` は `Owner.new` を指す。
  `described_class.parse` は `Owner.parse` として出る。
  `let(:result)` や `subject(:result)` の名前は spec 自身のヘルパーなので、その名前も、レシーバのない `result` の呼び出しも、変更メソッド `result` への言及にならない。
  そのブロックが一つのクラスを作るときは、`let(:cart) { Cart.new }` のように、`cart.total` は `Cart#total` として出る。
  暗黙の `subject`、共有 example グループ、`spec/support` のヘルパーは読まない。
  別のファイルで定義した共有グループの example は、候補ファイル全体を読む。
- データベースサーバーを使う Rails アプリの base と head は、両方のリビジョンの `config/database.yml` が `TEST_ENV_NUMBER` でテスト用データベースを名付けていない限り、1 つのテスト用データベースを共有する。
  そのとき `run` はプロセスを 1 つずつ動かす（Rails アプリの節を参照）。
  起動したアプリの中でしか読めない `database.yml` では、共有しているかを判断できない。
  MySQL では動かしておらず、共有する名前は Active Record による `database.yml` の読み取りだけで試した。
  テストスイートが試すのは Rails プロジェクトの形だけである。
  Rails の手順は、PostgreSQL 16 と SQLite を使う Rails 8.1 のアプリで測った。
- RSpec のすべての example の外で起きたエラー（`after(:suite)` フックの中など）は、example が 1 つも走らなかったときだけ報告する。

## 開発

```sh
ruby -Ilib test/run.rb
```

エンジンテストは一時 git リポジトリを作り、context、実行、フレーク、タイムアウト、シグネチャ変更の破棄を見る。
`test/jitcatch/test_shop_demo.rb` はショップのフィクスチャを作り直し、`context` と `run` を `examples/runs/*/context.txt` および `run.txt` とバイト単位で比べる。

gem は RBS のシグネチャを `sig/generated/` に入れて配る。
これは `lib/` の rbs-inline コメントから書き出したものだ。
Ruby 3.4 以降では、次のコマンドでシグネチャを書き直し、Steep で `lib/` を検査する。

```sh
bundle exec rbs-inline --output=sig/generated lib
bundle exec steep check
```

## ライセンス

MIT
