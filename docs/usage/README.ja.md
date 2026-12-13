# コマンドとオプション

[jitcatch](../../README.ja.md)

## 使い方

変更をレビューするエージェントは、その差分向けのテストを書く。
新しい振る舞いだけを書いたテストは親で落ち、回帰の証拠にならない。
親がすでに満たしていて変更後に落ちるテストは、古いコードが満たしていた主張を新しいコードが壊したことを示す。
jitcatch はそのテストを両方のリビジョンで走らせ、フレークと、ほかのいくつかの非シグナルを除いて、残ったものを出す。

方法は Meta の catching JiT tests に沿う（[Harden and Catch](https://arxiv.org/abs/2504.16472)、Meta での報告は [Just-in-Time Catching Test Generation at Meta](https://arxiv.org/abs/2601.22832)）。

Ruby 3.4 以降。
追加の gem はない。
`minitest` と `prism` は Ruby に付いている。
`jitcatch --version`（または `-v`）は `jitcatch 0.2.1` を出し、`--help` はコマンドの一覧を出す。
git から入れた gem のように jitcatch 自身の git のチェックアウトから動くときは、`jitcatch 0.2.1 (1fbcd18)` のようにコミットも出す。
RSpec の候補には、実行する場所に `rspec-core` が要る。
プロジェクトの bundle に入れるか、`Gemfile` が無いプロジェクトならその Ruby にインストールしておく。
`BASE` は親のリビジョン、`HEAD` は変更である。
どちらもコミットを指す。
未コミットのファイルは diff に入らない。

候補のファイルはスクラッチディレクトリに自分で書く。
Minitest のファイルは `require "minitest/autorun"` で始め、リポジトリがライブラリを読むのと同じ `require` を書く。
RSpec のファイルは `*_spec.rb` という名前にし、プロジェクト自身の spec と同じく `require "spec_helper"` か `require "rails_helper"` で始める。
実行は jitcatch が行う。
`reported` の各行を、意図と diff と照らして判断する。
ブリーフの意図は `BASE` から `HEAD` までのコミットメッセージである。
各メッセージの末尾で git がトレーラーとして読む行（`Co-Authored-By:` など）は含めない。
likely-regression は、振る舞いが変わり、意図がその変更を求めていないとき。
intended は、意図がその変更を求めているとき。
unclear は、意図だけでは決められないとき。

`examples/fixtures/shop` はセント単位のカートである。
小計が 10000 セントに達すると 10% のボリューム割引が付く。
税は 8% で、端数は half up。
既存テストは 10000 セントちょうどを見ていない。
`ruby script/setup_shop` は `examples/shop` に git の履歴を書く（このディレクトリは gitignore してある）。

| リビジョン | 内容 |
| --- | --- |
| `base` | 最初のカート。 |
| `regression` | SAVE5 クーポンを足し、閾値の比較を `<` から `<=` に変える。メッセージはクーポンのことだけを書く。 |
| `intended` | 閾値を 5000 セントに下げる。メッセージはその変更が意図的だと書く。 |

```sh
ruby script/setup_shop
bin/jitcatch context --repo examples/shop base regression
bin/jitcatch run --repo examples/shop base regression examples/runs/regression/tests
```

`context` は意図を出し、変更されたメソッドを 1 ブロックずつ出す。
この実行からは次のとおり。

```
intent:
  Add SAVE5 coupon (500 cents off before tax).
  Apply the coupon with Cart#apply_coupon. SAVE5 subtracts 500 cents
  from the taxable amount before tax. Unknown codes raise
  Shop::UnknownCoupon.
```

`m05` は閾値のメソッドである。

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

`run` はテストを 2 件残す。
全文は `examples/runs/regression/run.txt`。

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

reported の 2 件は、どちらも likely-regression である。
10000 セントちょうどでは割引が 1000、割引後の税込み合計が 9720 になる。
head は 0 と 10800 を返す。
10800 は割引なしの税込み合計である。
意図が頼んでいるのはクーポンの追加だけである。
SAVE5 の 3 件は base で落ちる。
`apply_coupon` と `Shop::UnknownCoupon` がまだ無いためで、候補にならない。

もう一方の履歴は、意図した変更である。
変わるのは定数だけで、メソッド本体は同じなので、`context` はそのメソッドを `affected` と出す。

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

全文は `examples/runs/intended/context.txt` と `examples/runs/intended/run.txt`。
reported の 2 件は intended である。
メッセージは、5000 セント以上の注文を 10% 引きにする、と書いている。
新しい規則を直接書いたテストは base で落ち、候補にならない。
base で通り head で落ちる結果の形は、回帰の実行と同じである。
分けているのはコミットメッセージである。

終わったらスクラッチディレクトリは消す。
プロジェクトのスイートに残すのは、そのテストを採用するときだけである。
likely-regression のテストは、バグを直したあとに置ける。
intended のテストは、古い振る舞いを書いている。

branchout の特性テストも、Minitest のファイルとしても RSpec の spec（`--format rspec`）としても候補にできる。
base のリビジョンのチェックアウトで `--require-by-name` を付けて出力する。
そうすると、それぞれの側が自分のワークツリーのコードを読み込む。
これを付けずに出力したテストは `require_relative` か絶対パスを持つ。
チェックアウトの `.jitcatch/` の下に出力したテストのように、そのパスがワークツリーの中を指すなら問題ない。
ワークツリーの外を指すと、両側が同じファイルを読み、すべての行が `no_signal` になる。

別のリポジトリでは、そのリポジトリが作業ディレクトリでなければ `--repo` を渡す。

```sh
jitcatch context --repo DIR BASE HEAD
jitcatch run --repo DIR BASE HEAD TESTS_DIR
```

### 大きなリポジトリのディレクトリにある gem

gem がリポジトリの中のディレクトリにあり、そこに自分の `lib/`、`Gemfile`、`Gemfile.lock` を持つときは、そのディレクトリから jitcatch を実行する。
たとえば `ruby/` なら次のようにする。

```sh
cd ruby
jitcatch run BASE HEAD catch
```

すると、各候補、バンドルの検査、`--setup`、各 `rerun:` 行は、それぞれのチェックアウトの `ruby/` で実行される。
`-Ilib` は `ruby/lib` を指し、`BUNDLE_GEMFILE` は `ruby/Gemfile` を指し、Bundler の設定は `ruby/.bundle/config` から読む。
`TESTS_DIR` と再実行の行は `ruby/` からのパスで書くので、再実行の行は jitcatch を実行した場所から動く。
リポジトリのルートから `--repo ruby` を渡しても同じ実行になる。
レポートは `head` の下でそれを示す。

```text
head 6af3acfb1a733406d202eaed737b7dabfbece7fa
directory ruby (candidates, the bundle check, and each rerun line run here; file paths are from the repository root)
```

差分、変更されたメソッド、バックトレースのフレームは、git が書くとおりリポジトリのルートからのパスのままである (`ruby/lib/shelf.rb`)。
`context` はロックされた gem を `ruby/Gemfile.lock` から読む。
`context` の Rails の部分 (ルート、モデル、コントローラ、`readers:`) と、`exe/` と `bin/` の下のスクリプトは、リポジトリのルートにあるものだけを読む。

### オプション

| フラグ | コマンド | 効果 |
| --- | --- | --- |
| `--json` | `context`, `run`, `assess` | 同じ内容を JSON で出す。 |
| `--repo DIR` | `context`, `run` | 読む git リポジトリ、またはその中の実行するディレクトリ (上を参照)。既定は作業ディレクトリ。 |
| `--all-readers` | `context` | `readers:` の行を、スコアの高い 10 行だけでなく全部出す。 |
| `--coverage FILE` | `context` | 既存テストの grep の代わりにこのファイルを使う。JSON は `"format": "jitcatch-coverage-v1"` と `tests` 配列を持つ。例は `examples/coverage/jitcatch-coverage-v1.sample.json`。 |
| `--reruns N` | `run` | base で通り head で落ちたあとの、head での追加実行回数。既定は 2。`0` でフレーク検査をしない。 |
| `--timeout SEC` | `run` | テストファイルを止めるまでの秒数。head に `config/application.rb` があれば既定は 60 で、それ以外は 10。Rails アプリは新しいチェックアウトごとに起動して `db/schema.rb` を読み込むからである。最小は 1。 |
| `--workers N` | `run` | 同時に実行するテストファイルの数。ワーカーごとに base と head の worktree を持つ。既定は 1。1 つのワーカーは Ruby プロセスを 2 つ同時に動かすので、ワーカーを増やして速くなるのは CPU が空いているときだけである。N によらずレポートは同じになる。 |
| `--number-database-url` | `run` | `--env` で渡した `DATABASE_URL` のデータベース名に各チェックアウトの `TEST_ENV_NUMBER` を足し、base と head にそれぞれのデータベースを持たせる（Rails アプリの節を参照）。`--env DATABASE_URL` が要る。 |
| `--setup CMD` | `run` | 候補の前に、各チェックアウトで `CMD` を `/bin/sh` で一度ずつ走らせる。その側の `TEST_ENV_NUMBER`、`DATABASE_URL`、`--env` で渡した変数を渡し、`--env` で別の値を渡さない限り `RAILS_ENV=test` も渡す。`--setup 'bin/rails db:create db:schema:load'` なら、各側のスキーマをそれぞれのテスト用データベースに読み込む。失敗すると終了コード 3 で終わる。 |
| `--setup-timeout SEC` | `run` | `--setup` とバンドルの確認を、チェックアウトごとに止めるまでの秒数。指定しなければ `--timeout` を使う。混んだマシンではスキーマの読み込みがテストファイルの制限より長くかかることがある。最小は 1。 |
| `--serial` | `run` | Ruby プロセスを 1 つずつ動かす。ファイルの base 側を走らせてから head 側を走らせる。worktree の外の決まったパスに書く候補や、決まったポートで待ち受ける候補のためのものである。`--workers` に 1 より大きい値は渡せない。Rails アプリの base と head が 1 つのテスト用データベースを共有するときも、`run` は `warning:` を出してこのように動かす（Rails アプリの節を参照）。テキストのレポートは `serial` と出し、`--json` は `"serial": true` を記録する。 |
| `--env NAME` | `run` | この環境変数を今の環境からテストのプロセスへ渡す。複数の名前は繰り返して渡す。実行結果には値ではなく名前を記録する。設定されていない名前は `env_unset` 行に出す。これはエラーではなく注記で、その名前なしで実行したのでコード自身の既定値が使われたことを示す。名前だけを受け取る。`--env DB_PORT=55801` はシェルでの書き方を示して止まる。`export DB_PORT=<value>` のあとに `--env DB_PORT` を渡す。再実行の行は値をシェルから読むからである。 |

| コマンド | 引数 |
| --- | --- |
| `jitcatch context` | `BASE HEAD` |
| `jitcatch run` | `BASE HEAD TESTS_DIR` |
| `jitcatch assess` | `run --json` が書いた `RUN.json` |

最初のコミットを見るときは、`BASE` に `ROOT^` を渡す。
ルートコミットの親は空のツリーとして読む。

`BASE` が `HEAD` の祖先でないとき、diff は `BASE` にしかないコミットも打ち消す。
そのとき `context` と `run` は `head` の下に `warning:` 行を出す。
その行は、そのコミットの数と、代わりに `BASE` に渡すマージベースを示す。
2 つが同じコミットを指すときも、`warning:` 行がそう示す。

`assess` は run の警告、件数、候補の行を再出力する。
掛けるルールは `run` と同じである。
行には失敗の最初の行か、Minitest の差分の期待行と実際行が出る。
そのどちらかが 100 文字を超えると、値の違う Hash のエントリか Array の要素か、最初に違う桁のまわりと `^ column N` の印を出す。
この印は、追加行が削除行を置き換えるときだけ出る。
差分の別々の場所にある 2 行は、それぞれ 61 文字で切る。
失敗した `assert_raises(X)` の行には、代わりに来たエラーを示す Minitest の `Class:` 行と `Message:` 行も出る。
RSpec の `be` と `equal` の行には `expected` 行と `got` 行が出る。
rspec-mocks の引数違いの失敗では、呼び出しの行と `expected:` 行と `got:` 行が出る。
どちらも `assess:` の行にも `fail_on_base` の行の `base:` の下にも出る。
別のエラーから上げられたエラーの行には、`cause: KeyError: key not found` のように元のエラーのクラスとメッセージが出る。
RSpec は元のエラーを自分で出力する。
Minitest は出力しないので、jitcatch は Minitest の候補の各プロセスに `-r` で `lib/jitcatch/minitest_report.rb` を読み込み、Minitest のエラーの文に元のエラーを足す。
`rerun:` の行はこれを読み込まない。
行の 1 行が 300 文字を超えると、`FrozenError` に出た凍結 Array 全体のような行でも、最初と最後の 150 文字を残し、そのあいだを `... (+N characters; the whole message is in --json) ...` にする。
マッチャーが受け取ったエラーでは、長いパスのあとの末尾に違いがあることが多いからである。
その行が、下に RSpec の `Diff:` を持つメッセージの最初の行なら、行はその diff で消えた行と加わった行（最大 8 行）を足す。
`have_attributes` はレコードと両方の属性の Hash を 1 行に出すので、`-:state => "pending",` と `+:state => "draft",` のように違う属性がこれで見える。
`--json` はメッセージ全体を残す。

```sh
bin/jitcatch run --json --repo examples/shop --reruns 2 --timeout 10 base regression examples/runs/regression/tests > run.json
bin/jitcatch assess run.json
bin/jitcatch assess --json run.json
```

| 終了コード | 意味 |
| --- | --- |
| 0 | コマンドは完了した。候補が見つかっても 0 のまま。 |
| 1 | 使い方の誤り。 |
| 2 | git の失敗。 |
| 3 | `run` は何もテストしなかった。ある側がセットアップの確認に失敗したか、どちらの側でも候補ファイルが 1 つも読み込めなかったか、すべての行がある側でタイムアウトしたか、データベースかテーブルが見つからなかった。 |

### テストが呼んだメソッドを調べる

Ruby の行カバレッジは、ファイルを読み込むだけで `def` の行を数える。
呼び出しを調べるには、`Coverage.start(methods: true)` で計測し、`Coverage.result` を `JitCatch::CoverageFile.method_lines` に渡す。
呼ばれたメソッドの定義行を、カレントディレクトリか `root:` に指定したディレクトリからの相対パスごとに返す。

サンプルの shop で `regression` ブランチに切り替え、次の内容を `collect.rb` に保存する。
テストごとに Ruby を起動する。
Minitest より先にこのファイルを読み込むと、テストが終わった後に終了時の処理が走る。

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

そのプロセスでの準備と後片付けも計測に含まれる。
複数のテストを調べるときは、それぞれの結果を `tests` 配列にまとめる。
v1 は行番号を使うため、同じ行にある複数の定義を区別できない。
`attr_reader` などで生成したメソッドは Ruby のメソッド別の計測に含まれない。

### 結果

| 区分 | 意味 |
| --- | --- |
| `no_signal` | base でも head でも通った。 |
| `fail_on_base` | 親がそのテストを満たさなかった。新しい機能だけを書いていることが多い。テキストの報告は、その行の下に base で起きたことを `base: error NoMethodError undefined method 'apply_coupon' for an instance of Shop::Cart` のように出し、次の行に head で起きたことを出す。変更でテストが通るようになったときは `head: pass`、head が別の失敗をしたときはその失敗、同じ失敗のときは `head: fail, the same as base` となる。 |
| `flaky` | base で通り head で落ちたあと、再実行が同じ落ち方をしなかった。捨てる。 |
| `discarded` | base で通り head で落ちたあと、ルールが除いた。`assess:` には残る。 |
| `reported` | base で通り head で落ち、ルールは除かなかった。この行を判断する。 |

`generated` はテストメソッドの数である。
`candidates` は、破棄ルールの前に、base で安定して通り head で落ちた数である。
`reported` はそのあと残った数である。

タグはヒントであり、判断そのものではない。
`touches:changed_method` は、テストが diff の変更したメソッド名を含んでいる。
`Owner.new` は、その `Owner` の `initialize` だけの名前として数える（`Mismatch.new` は `Spec#initialize` を指さない）。
変更したコンストラクタが関連メソッドになるのは、テストがほかの変更メソッドの名前を含まず、その呼び出し元も通らないときだけである。
`touches:changed_constant` は、テストが diff の変更した定数名を含んでいる。
`touches:changed_dependency` は、ロックしたバージョンが変わった gem の中からエラーが出た。
gem の中から始まったエラーには `touches:changed_method` を付けない。
`touches:unchanged_caller` は、diff が編集していない入口を通り、その入口から変更メソッドへ届いている。
`discard:signature_change`、`discard:load_error`、`discard:timeout`、`discard:no_database`、`discard:no_table` は、候補を除いたルールの名前である。
`discard:signature_change` は、削除したメソッドや新しいシグネチャが壊した呼び出しを、テスト自身がしているときだけ使う。
メンバーが変わった `Data` や `Struct` のクラスの `new` をテストが呼ぶときも使う。
たとえば `Record.new(...)` が `missing keyword: :media` で失敗するときである。
そうした行は発見ではなく、次の行が何が変わったかを示す。
たとえば `candidate is out of date with head: CatalogService::Record (k07) changed its definition; update the call at ../cand/stale_spec.rb:5 to head's code, or drop the test` となる。
`--json` では `out_of_date` が `id`、`name`、`change` (`removed`、`parameters`、`definition`)、`call` を持つ。
変更されていないコードがその呼び出しをしているときは、行を報告する。
たとえば `class B < A` が、head で削除した `A#helper` をまだ呼んでいるときである。
その行には、呼び出しの位置を示す `caller:unchanged:lib/b.rb:5` を付ける（diff が書いた行か、変更メソッドの中の行なら `caller:changed:`。`--json` の `changed_lines` は、各ファイルの hunk が書いた head の行を並べる）。
関連 id（`m05`、無ければ `-`）は、経路上に変更メソッドが複数あるときの、最も下流の変更メソッドである。
失敗のバックトレースが変更メソッドを通るときは、そのうち最も内側のものである。
フレームの行は head の行として読むので、base でその行にあったメソッドには当たらない。
外側のフレームはそれを呼んだだけなので、この選択は推測ではない。
`related:guess` は、id を選んだ根拠が複数の変更メソッドを指している。
たとえば、テストが変更されていない呼び出し元だけを含み、その呼び出し元から複数の変更メソッドへ届くときである。
その行の次の行は、候補をすべて名前と id で並べる。
たとえば `related guess: Shop::Cart#volume_discount_cents (m05), ranked first of 3: Shop::Cart#coupon_discount_cents (m02), Shop::Cart#taxable_cents (m04), Shop::Cart#volume_discount_cents (m05)` となる。
`--json` では `method_ids` が同じものを持つ。
この選択は、diff が追加したメソッドより base にあったメソッドを選ぶ。
ただし、追加したメソッドの呼び出しを足しただけの編集（`--json` の `forwards_to_added`）は、その追加したメソッドより下に置く。
`net - volume` が `net - volume - coupon(n)` になる編集がその例で、新しい値は追加したメソッドから来る。
テストが変更されていない呼び出し元を通してだけ届くメソッドの中では、テストが名指しする入口から最も多くの呼び出しを下ったメソッドを選ぶ。
たとえば、リクエストスペックが 1 回下の `LoansController#officer` と 5 回下の `Borrower#approved_cents` に届くときは `Borrower#approved_cents` を選ぶ。
`--json` の `caller_depths` がその回数を持つ。
変更されたスクリプトを起動するテストは、そのコードが呼ぶ変更メソッドより先に、スクリプトの `exe/tool <main>` を選ぶ。
起動するたびにそのコードは動くが、その下のメソッドはそれを選ぶコマンドのときだけ動くからである。
たとえば、使い方の文言が変わった `quint_driver bogus` のテストは `related guess: exe/quint_driver <main> (m01), ranked first of 3: exe/quint_driver <main> (m01), QuintDriver::Spec#outline (m10), QuintDriver::Targets.report (m14)` となる。
テストが待つ例外を head が上げなくなった行 (`X expected but nothing was raised.`) では、`raise` の引数だけを変えた編集 (`--json` の `edits_only_raise`) を候補から外す。
そのメソッドはどの呼び出し元よりも下にあるが、head はもうそこへ届かず、上げなくなった原因はそれを呼ぶ側にあることが多い。
上位の二つを id でしか並べられないときは、どれも選ばない。
その行は `related guess: none; the test reaches 7 changed methods equally and no frame of head's failure is in one: Book#apply_catalog_record (m02), LoanRules.for (m03), ...` となり、id の位置に `-` が出て、`method_id` は `null` になる。
その行は次の一手で終わる。
それらのメソッドか、メソッドを持たない変更されたファイル (ビューなど) のどれが head の値を作るかを、行に出る `git diff --stat BASE HEAD` から探す。
この行には、テストが `method_ids` のどれか一つの名前を含めば `touches:changed_method` を付ける。
id が最も小さいものだけを見るのではない。
`message_varies` は、head が再実行のたびに同じ落ち方をしてメッセージだけが動き、base が再実行のたびに通ったことを言う。
レコード全体ではなく、テストが決めるフィールドを比べるとよい。
`related:dynamic` は、関連する変更メソッドはないが、テストが `dynamic_callers:` のメソッドを呼んでいる。
その行の次の行が `related: none, Emit.looked_up sends render to a receiver the source does not name` のようにそれを言う。
