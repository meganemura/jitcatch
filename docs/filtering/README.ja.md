# 絞り込みの仕組みと Rails 連携

[jitcatch](../../README.ja.md)

## どう残すか

`context` は 2 つのリビジョンを diff し、ハンクを Prism でメソッドに対応づける。
変更メソッドは `m01`、`m02` と付く。
`exe/` か `bin/` にある拡張子のない実行ファイルで、`#!` の行に `ruby` があるものも読む。
その中の `def`、クラス、モジュールの外のコードは `exe/tool <main>` という一つのメソッドになるので、使い方の文言の変更も出る。
その `tests:` はそのパスを書いたテストファイルで、それを起動するテストはそのメソッドへの言及になる。
テスト以外の `.rb` ファイルのトップレベルのコード（`ruby lib/tool/run.rb` で動かすスクリプトや Rails の initializer にあるもの）はメソッドにならない。
変更がそこを書き換えたときは、`methods:` のあとの `top-level code changed, not listed: lib/tool/run.rb:47-49` の行が、その head の行を示す（`--json` では `unlisted_code`）。
ブリーフに出るクラス、メソッド、定数は、トップレベルの `if defined?(Rails)` の中にあってもトップレベルのコードではない。
トップレベルの `class_eval` のブロックの中の `def` はブリーフに出ないので、その行はトップレベルのコードになる。
`Gemfile.lock` が変わったときは、`dependencies:` に gem ごとに `gem 旧 -> 新` を出す。
変わった定数は `k01` で、その定数を読むだけで本体が変わっていないメソッドは `affected`（`via=k01`）になる。
あるファイルから消えたメソッドを、head が別のファイル（テストファイルも含む）で同じ名前で定義していれば、それは `moved` になる。
新しい場所で出し、`moved_from=` が元のファイルを示す。
複数のファイルが定義しているときは、diff が触ったファイルを先に選ぶ。
定数も同じで、別のファイルへ移って値が同じなら `moved` になり、`moved_from=` が付き、その定数を読むメソッドは `affected` にならない。
移るときに値も変わった定数は、`moved_from=` 付きの `modified` になる。
`attr_reader`、`attr_writer`、`attr_accessor`、`Struct.new` や `Data.define` のメンバーが定義する読み書きのメソッドもメソッドとして数え、ソースには名前一つの形（`attr_reader :seed`）が出る。
そのため、その行から外した名前は `removed` になり、行に残った名前は変わらない。
`*FIELDS` の形で渡したリストも、同じファイルがその前に `FIELDS = %i[x y].freeze` のようにシンボルのリストを入れていれば数える。
このとき各メンバーは、そのリストの中の自分のシンボルの行を持つ。
クラス本体に書いた Active Record の三つのマクロもメソッドを定義する。
`scope :recent, -> { ... }`（または `scope(:recent) { ... }`）はクラスメソッド `Post.recent` になり、文全体がソースになる。
その本体の中の呼び出しは `Post.recent` からの呼び出しになる。
`delegate :name, to: :author` は `Post#name`（`prefix: true` なら `Post#author_name`）になり、名前一つの形とオプションがソースになる。
そのため `to:` を変えると、その行のすべての名前が変わる。
`enum :status, { draft: 0, live: 1 }` は値ごとに `Post#draft?`、`Post#draft!`、`Post.draft`、`Post.not_draft` を定義し、`prefix:`、`suffix:`、`scopes: false`、`instance_methods: false` も反映する。
ソースはその値一つの形（`enum :status, draft: 0`）なので、一つの値を変えるとその値の四つのメソッドだけが変わる。
Rails 8 で取り除かれた `enum status: {...}` の形は読まない。
Grape のエンドポイントもメソッドになる。
スーパークラスが `Grape::API`（またはアプリ自身の基底クラスのように `API` か `Api` で終わる名前）のクラスでは、`resource :things do` の中の `post "/refresh" do ... end` は `Things#POST /things/refresh` になる。
そのパスは、クラスの `prefix` と、`resource`、`resources`、`namespace`、`group`、`segment`、`route_param :id`（`:id`）の区切りをつないだものである。
ソースはそのブロックで、直前の `desc` と `params` の文も含む。
ブロックの中の呼び出しはエンドポイントからの呼び出しになるので、そこから呼ばれるメソッドの `reachable_from` にエンドポイントが出る。
テストが送るリクエスト（`post "/api/things/7/refresh"` など）は、動詞が同じで、パスの末尾がエンドポイントの区切りと一致するエンドポイントを名指しする。
`:param` は任意の一つの区切りに一致し、その前の区切りはマウント先として扱う。
API クラスやテストが、そのファイルで代入した文字列の定数を埋め込むパス（`namespace VERSION`、`post "#{ACTION}/now"`、`post "#{API_ROOT}/things"`）は、その文字列として読む。
テストでは、それ以外の埋め込みは任意の一つの区切りに一致する（`"/things/#{thing.id}/refresh"`）。
パスがそれで始まるとき（`"#{api_root}/things"`）は、任意のマウント先に一致する。
`route_param` などのパスのブロックの直前の `desc` と `params` は、その中の最初のエンドポイントに含める。
そのテストは `tests:` と `entry_point_tests:` に並び、それを送る候補には `touches:changed_method` が付く。
API クラスがそれ以外の方法でパスを計算するエンドポイントは、その部分をソースのまま波かっこに入れて名付ける（`Books#GET /books/{Settings.legacy}/list`）。
そのエンドポイントはどのリクエストにも一致せず、ファイルと行を示す `warning:` が出る。
Rails アプリでは、`context` と `run` は `config/routes.rb` が描くルート（`resources`、`resource`、`namespace`、`module:`、`as:`、`controller:` を持つ `scope`、`member`、`collection`、`on:`、`root`、`to:` か `=>` か `controller:` と `action:` を持つ動詞）を読む。
そのため、候補がパスヘルパー（`post things_path`、`patch thing_url(thing)`）やパスに送るリクエストは、それを受けるコントローラーのアクション（`ThingsController#create` など）を名指しする。
ヘルパーとコントローラーの名前は、Active Support の語形変化と、`config/initializers/inflections.rb` にあるリテラルの `irregular`、`uncountable`、`singular`、`plural`、`acronym` の呼び出しから、Rails と同じように決める。
たとえば `resources :people` は `person_path` を描き、`resources :news` は `news_index_path` と `news_path` を描く。
`inflect.acronym "API"` があれば、`resources :api_keys` は `APIKeysController` に届く。
そのファイルが実行時に組み立てる規則は読まない。
ルートが描くコントローラーのアクションが変わると、その `tests:` には、リクエストがそこに届くテストファイルと、コントローラーを名指しして `post :create` のようにアクションを呼ぶコントローラーのテストが、送るもの付きで並ぶ（`spec/requests/things_spec.rb via POST things_path`）。
アクション名の grep は `create(:thing)` に当たり、`post things_path` を見落としていた。
どのルートも描かないアクションは、これまでどおり grep を使う。
`draw` で読むファイル、ループ、concern などで描くヘルパーは読まない。
そのとき `run` は `warning: 1 candidate request names a path helper config/routes.rb does not draw (report_path), so it is tied to no controller action.` を出す。
クラス本体の条件分岐の中にある `def` や読み出しメソッド（`attr_reader :x if cond`）も数える。
分岐はすべてが順に走ったものとして読むので、分岐の中の引数のない `private` は条件分岐の後にも効く。
Concern の `included do`、`prepended do`、`class_methods do` ブロックの中にあるものも数える。
片方の側にしか無いクラスやモジュールも定数として `added` か `removed` になり、ソースには宣言の行が出る。
各メソッドには、旧ソースと新ソース、ライブラリ内の呼び出し、そこへ届く入口（`reachable_from`）、それに言及している既存テストが出る。
変更された `initialize` には `built_by:` も出る。
これは `new` のほかにそれを走らせる呼び出しで、Active Record のモデルの `create`、`create!`、`build` と、そのクラスを作る FactoryBot のファクトリーごとの `build(:loan)` と `create(:loan)` である。
その `tests:` には、そのどれかか `Owner.new` を呼ぶテストファイルが、呼んでいるもの（`spec/models/loan_spec.rb via create(:loan)`）と一緒に出る。
テストが `initialize` をその名前で呼ぶことはないので、コンストラクタには grep の結果を出さない。
`attr_reader` や `Data.define` のメンバー（`Targets::Hit#code`）の名前は短い語が多いので、grep の結果は、そのクラスかそれを囲む名前空間の名前（`Hit` か `Targets`）も書いたファイルに限る。
`tests:` の行が示すファイルは5つまでで、よいものから順に並ぶ。
その順は、呼び出しを書いたファイル（`via ...`）、メソッドのクラスかモジュールの名前も書いた grep の結果（`Targets.scan` なら `Targets`。`scan` は `String#scan` でもあるため）、残り、であり、それぞれの中はファイル名の順である。
行末の `(+3 more)` は省いたファイルの数を示す（`--json` では `existing_tests_omitted`）。
`test/fixture/depot/app/` のように、`test/` や `spec/` の下に置いたフィクスチャのプロジェクトの `app/`、`lib/`、`config/`、`db/` にあるコードはテストではないので、`tests:` に出さない。
ファクトリーは `spec/factories` と `test/factories` から、読み込まずにソースとして読む。
クラスはまず `class:`（定数、文字列、シンボル）から、次に親（`parent:` か、入れ子の外側のファクトリー）から、最後に名前を camelize したものから決まり、`aliases:` の別名も同じクラスを作る。
ファクトリーは、その関連が作るクラスにも数える。
関連とは、ファクトリーの名前と同じ素の `borrower`、`association :borrower`（`factory: :user` も）、`association` を呼ぶ属性ブロックで、そのファクトリーか継承元に書いたもののことで、関連の関連もたどる。
そのため `create(:loan)` は `Borrower` も保存する。
trait の中の関連は、その trait を名指しする呼び出しにだけ数える。
`:loan` の trait `:cosigned` が cosigner を作るなら、`create(:loan)` ではなく `create(:loan, :cosigned)` と `build(:loan, :cosigned)` が加わる。
`create(:loan, :cosigned, amount_cents: 5)` と書いたテストは、`create(:loan)` と `create(:loan, :cosigned)` の両方を挙げる。
ファクトリーは親と入れ子の外側のファクトリーの trait も使う。
ファクトリーの外で定義した trait と、別の trait を含む trait はたどらない。
ソースからクラスが決まらないファクトリーはたどらず、理由と一緒に `factories_skipped:` に出す。
実行時に計算する `class:`、そこで読んだファクトリーにない親、どのファイルも定義しないクラスがこれに当たり、最後のものはアプリが設定する活用（`ApiKey` と `APIKey`）で起こりうる。
アプリのクラスではなく Ruby の値を作るファクトリー（API の応答の形を作る `class: Hash` や、`Array`、`Data`、`Object`、`OpenStruct`、`Set`、`String`、`Struct`）は除き、そこにも出さない。
Active Record のモデルのクラス本体がコールバックかバリデーション（`after_save :count_save`、`validate :check`、またはそのどちらかの `if:` や `unless:`。`validates :amount, presence: true, if: :checked?` もこれに当たる）で名前を挙げるメソッドには `run_by:` が出る。
これは Rails の規則でそのメソッドを走らせる呼び出しで、後ろに名前を挙げた行が続く。
save のコールバックには `Loan.create`、`Loan.create!`、`Loan#save`、`Loan#save!`、`Loan#update`、`Loan#update!` と、そのクラスのファクトリーごとの `create(:loan)` と `build(:loan)` が出る（create のコールバックには update が、update のコールバックには create が出ない）。
バリデーションにはさらに `Loan#valid?`、`Loan#invalid?`、`Loan#validate`、`Loan#validate!` が出る。
バリデーションか、commit や rollback のコールバックに `on:` があるときは、その文脈の呼び出しだけを残し、行にもその `on:` を出す。
`before_validation :mark_pending, on: :create` には update が出ないので、`update!` を呼ぶメソッドはそこへ届かない。
`on: :update` には create もファクトリーも出ない。
アプリ独自の文脈（`on: :publish`）は文脈を受け取る呼び出しからしか走らないので、`Loan#save`、`Loan#save!` と四つのバリデーションの呼び出しが出る。
シンボルで書いていない `on:` は何も絞らない。
destroy のコールバックには `Loan#destroy` と `Loan#destroy!` が出る。
そのようなコールバックから届くメソッド（`reachable_from`）にも同じ行が出る。
テスト以外のメソッドがソースに書いた形でその呼び出しをするとき（`LoanDesk.open` の中の `Loan.create!` や、`Loan` のメソッドの中の `update!`）、そのメソッドとその呼び出し元が `reachable_from` に加わる。
そのため `LoanDesk.open` を呼ぶテストはそのコールバックを指す。
引数のように、ソースが型を決めないローカル変数やインスタンス変数への呼び出しは、Rails がその名前から決めるモデルへの呼び出しとして読む。
そのため `Teller#renew(loan)` の中の `loan.save!` は `Loan` の save のコールバックに届き、`record.save!` はどれにも届かない。
その `tests:` には、grep の結果に加えて、そのどれかを呼ぶテストファイルが出る（`spec/models/loan_spec.rb via Loan.create!`）。
`run` はその呼び出しをそのメソッドへの言及として数える。
`Loan#save` は、テストのソースからレコードのクラスが決まるとき（`loan = Loan.new`）に数える。
`build(:loan)` は保存しないので、コールバックが挙げるレコードへの呼び出しも同じテストがするとき（`build(:loan).save!` や、`valid?` を呼ぶ `expect(build(:loan)).to be_valid`）にだけ数える。
作ったレコードはソースが型を決めないローカル変数に入るので、その呼び出しのレシーバーは確かめない。
そのため `build(:loan)` の隣で別のレコードを保存するテストも数える。
作るだけのテストは `tests:` にも `run` の言及にも出ない。
Concern の中のコールバックの行、親クラスが宣言するもの、サブクラスへの呼び出しはたどらない。
言及しているテストがないときは `entry_point_tests` が出る。
`reachable_from` のうち public な入口について、そのクラスを書き、入口と同じ名前のメソッドを呼んでいるテストファイルである。
`--coverage` を渡すと、grep の代わりに JSON の行リストを使う。
ブリーフの最後には、変更メソッドを持つクラスやモジュールごとに `entrypoints <Const>:` の節が出る。
その節は、そのクラスの head での public メソッドを並べる（head に無ければ base のもの）。
変更メソッドが先に変更の種類つきで並び、残りは `unchanged` として続き、最大 12 件である。
`unchanged` のうち変更メソッドに届くものが先に並び、入らなかったメソッドの数を `(+N more)` と出す。
どちらかの側で `initialize` を定義するクラスは、その代わりに `Owner.new` を `Owner#initialize` の変更の種類つきで出す。
ただし、クラスが `new` を private にしている（`private_class_method :new`、または `class << self` の中の `private :new`）ときは出さない。
これはテストが呼べるメソッドであり、`run` はその名前も言及として数える。

`run` はリビジョンごとに git worktree を作り、スクラッチディレクトリをその worktree の `.jitcatch/` へコピーし、ファイルごとに 1 プロセスで実行する。

```sh
ruby -Ilib -I. -r<jitcatch>/lib/jitcatch/minitest_report.rb .jitcatch/<file> --seed 1
ruby -Ilib -I. -e 'require "rspec/core"; exit(RSpec::Core::Runner.run(ARGV))' -- \
  --format json --out .jitcatch-report.json --seed 1 --backtrace --no-color .jitcatch/<file>_spec.rb
```

このファイルは Minitest の結果を 1 つずつ `.jitcatch-report.json` に書き、行の名前と状態は Minitest の出力ではなくそこから取る。
そのため、テストが何を出力しても、テストが同時に走っても（`parallelize_me!`）、1 つの行は 1 つのテストを指す。

`*_spec.rb` という名前のファイルは RSpec で実行する。
ただし `minitest` を require するファイル（minitest/spec のファイル）は Minitest で実行する。
RSpec はワークツリーの `.rspec` を読むので、そこにある `--require spec_helper` も効き、`spec/` もロードパスに入る。
コマンドラインで渡したフォーマッタが、`.rspec` にあるフォーマッタに代わる。
1 つの example が 1 行になり、行の名前はその full description（`Cart#total sums the prices`）である。
テキストの報告にはその行番号（`cart_spec.rb:11`）も出る。
期待が外れた失敗は `fail`、それ以外のエラーは `error`、`pending` は `skip` になる。
RSpec がファイルを読む途中のエラーは、Minitest と同じく `<file>#load` の 1 行になる。

リビジョンに `Gemfile` があるときは、`-rbundler/setup` を付け、`BUNDLE_GEMFILE` をその `Gemfile` にして実行する。
そのため、それぞれの側は自分のロックファイルにある gem を読む。
それぞれの側には、git が追跡しないチェックアウトの `.bundle/config`（`bundle config set --local` が書く `BUNDLE_WITHOUT` などの設定）も写す。
相対パスの `BUNDLE_PATH` は、チェックアウトのディレクトリを指したままにする。
`run` はテストを実行する前に、側ごとに 1 回、その側が bundle とテストフレームワーク（Minitest の候補なら `minitest`、RSpec の候補なら `rspec-core`）を読めるかを確かめる。
`Gemfile` が無い側では、jitcatch を動かす Ruby にフレームワークがあるかを確かめる。
成功した実行は、`Gemfile` がある側ごとに `bundle base ok` を出す。
ある側が確認に失敗すると（たとえばロックした gem がインストールされていないとき）、その側ではすべての候補が読み込みに失敗し、`fail_on_base` や回帰のように見えてしまう。
そのため `run` は終了コード 3 で止まり、確認を動かした Ruby（バージョンとパス）、失敗した側、失敗したコマンド、その stderr の最後の行を出す。

```text
jitcatch: setup failed, so no test ran; a test cannot pass or fail on a side that cannot load
base <sha>
head <sha>
ruby 3.3.6 /opt/rbenv/versions/3.3.6/bin/ruby
setup head failed: ruby -e 'require "bundler/setup"; require "minitest"'
  Could not find gem 'jitcatch_absent_gem (= 9.9.9)' in locally installed gems.
  not passed: BUNDLE_WITHOUT (add --env BUNDLE_WITHOUT)
Run that command with that Ruby in a checkout of that side, fix what it says (often `bundle install` there; a bundle installed for another Ruby reads as gems not installed), and run jitcatch again.
```

確認に通った側でも、すべての候補が読み込むものを起動できないことがある。
たとえば、テスト用データベースが無い Rails アプリである。
すべてのファイルが両方の側でエラーになった `<file>#load` の行なら、どの行も base と head を区別できないので、`run` はやはり終了コード 3 で止まる。
そのときの最初の行は `jitcatch: every candidate file failed to load on both sides, so no row can tell base from head` で、側ごとに最初のファイルの再実行コマンドを示す `load base failed:` の行と、その下にエラーが出る。

この文は、終了コード 3 の報告がどれもそうであるように stdout に出て、stderr には何も出ない。
`--json` のときは、代わりに stdout に `{"command": "run", "error": "setup_failed", "stage", "rails_app", "ruby": {"version", "path"}, "base", "head", "setup_failed": [{"side", "commit", "command", "stderr", "not_passed"}]}` を出す。
`stage` は `setup` か `load` である。
`rails_app` は head に `config/application.rb` があるときに true になる。
そのときだけ、`load` の報告に `config/master.key` と `RAILS_MASTER_KEY` の助言を足す。
`assess` はこの文書を受け付けない。
失敗した側は、今の環境にあって `--env` で渡していない Bundler の設定（`BUNDLE_WITHOUT`、`BUNDLE_PATH` などの `BUNDLE_` で始まる変数）を `not passed:` の行（`--json` では `not_passed`）で名指しする。

どの行も変更について何も言えないまま、行を出して終わる `run` もある。
すべての行が、ある側でタイムアウトしたか、ある側でデータベースが見つからなかった（base か head での `NoDatabaseError`、`ConnectionNotEstablished`、`DatabaseConnectionError`）か、ある側でテーブルが見つからなかった場合である。
テーブルが見つからないとは、`PG::UndefinedTable`、MySQL の `Table '...' doesn't exist`、SQLite の `no such table` か `Could not find table` による `ActiveRecord::StatementInvalid` のことで、`db:create` で作ったまま何も入れていないデータベースで起きる。
このような `run` は何もテストしていないので、やはり終了コード 3 で終わり、指摘の無い変更のようには読めない。
テキストは `jitcatch: no row ran to a result on both sides (6 of 6 timed out), so this run cannot tell base from head` の行で始まり、そのあとにいつもの報告が続くので、各行のヒントも残る。
括弧の中は、行に現れた原因だけを `timed out`、`found no database`、`found no table` で示し、複数あれば `or` でつなぐ。
行がテーブルを見つけられなかったときは、2 行目がスキーマを読み込むように言う。
`--number-database-url` のときは、番号付きのデータベースを名指しする。
たとえば `` jitcatch: load the schema into app_test_wt1_1 and app_test_wt1_2: run jitcatch again with `--setup 'bin/rails db:create db:schema:load'`, which loads each side's schema into its own database, or call `ActiveRecord::Migration.maintain_test_schema!` in the test helper `` である。
各側のスキーマを読み込めるのは、各チェックアウトで走るコマンドだけである。
`--setup` がすでにコマンドを走らせていたときは、その行はそのコマンドを名指しし、各側のスキーマを読み込むコマンドを求める。
`--json` はいつもの run の文書を出し、その `untested` は、どの run でもそのような行の数を数える。

そのような行と、別の理由で base で失敗した行だけの `run` も、変更をまたいで比べたテストが無い。
モックの引数だけを確かめる候補がその例である。
この `run` も終了コード 3 で終わり、テキストは `jitcatch: no row compared base with head (6 of 7 found no table, and 1 failed on base), so this run cannot tell base from head` の行で始まる。
隠れた行が無く、すべての行が base で失敗した `run` は終了コード 0 で終わる。
直すのは候補の側であり、各行の `base:` の行がその理由を示す。
つまり終了コード 3 は、`untested` が 0 より大きく、base が通り何も隠れていない行が無いことを意味する。
比べた行があるときは、見出しに `warning:` の行が出る。
たとえば `warning: 6 of 7 rows found no table on a side, so they checked nothing; load the schema into ...` で、同じ助言が続く。
base でテーブルが見つからなかった `fail_on_base` の行には、`base:` の行の下に `hint:` の行が出る。
それは `hint: base found no table, so this row checked nothing; load base's schema into app_test_1` で、base の番号付きのデータベースを名指しする。
`--number-database-url` が無ければ `its test database` となる。

base が `--timeout` の半分以内で通り、head だけがタイムアウトした行は、タグ `head_only_timeout` を付けて報告する。
遅い起動ではこれを説明できず、head はループし続けるか、待ち続けているかもしれない。
テストが止めた時計を見て待つコードがそうなる。
そのヒントは base にかかった時間を示し、`hint: base passed in 0.1s; head did not finish in 5s, so head may loop or wait forever` となる。
この行は再実行せず、`untested` にも数えない。
base がそれより長くかかったときは遅い起動もありうるので、その行は `discard:timeout` になり、ヒントは `hint: head timed out after 10s, and base passed in 7.4s;` で始まる。
`--json` では、こうした行にだけ、base の `seconds` を 0.1 秒単位で丸めて載せる。
時間は実行のたびに変わるからである。

テストのプロセスは決まった環境変数と `--env` で名指しした変数だけを受け取るので、シェルにある名前が無いために、届かないコマンドやネットワークを待ち続けることがある。
ある行がタイムアウトすると、その行の `hint:` が、`--timeout` を延ばすよう言う前に、今の環境にあり、`--env` で渡しておらず、子プロセスが必要としそうな変数を名指しする。
それはネットワークの設定（大文字でも小文字でも `HTTPS_PROXY`、`NO_PROXY`、`ALL_PROXY`、`HTTP_PROXY`、そして `SSL_CERT_FILE`、`SSL_CERT_DIR`、`NODE_EXTRA_CA_CERTS`）か、head の Ruby ファイルか候補がリテラルで読む名前（`ENV["QUINT"]`、`ENV.fetch("QUINT")`、`ENV.key?("QUINT")`）である。
ネットワークの設定を名指しするのは、head の Ruby ファイルか候補が HTTP クライアント（`net/http`、`open-uri`、`faraday`、`httparty`、`excon`、`http`、`httpx`、`httpclient`、`rest-client`、`typhoeus`）を require するか、head の `Gemfile.lock` にそのどれかがあるか、その中の文字列、バッククォート、引数の並びがネットワークから取ってくるコマンドで始まるときだけである。
そのコマンドは `"npx `、`"npm `、`"curl `、`"wget `、そして `bundle`、`gem`、`git` のあとに `install`、`update`、`clone`、`fetch`、`pull` が続くもの（`system("bundle", "install")` など）である。
スクリプトファイルが走らせるコマンドは見ない。
そのため、ローカルの SQLite だけを使うアプリのスペックでは名指ししない。
たとえば `hint: base and head timed out after 10s; jitcatch did not pass HTTPS_PROXY QUINT, so add --env HTTPS_PROXY --env QUINT if the file needs them, then raise --timeout if it needs longer` となる。
`--env` で渡したのに今の環境で設定されていない名前は、それらより先に出る。
たとえば `hint: base and head timed out after 10s; --env QUINT passed nothing, because QUINT is not set, so set it if the file needs it, then raise --timeout if it needs longer` となる。
そのような名前が無ければ、ヒントは `hint: base and head timed out after 10s; raise --timeout if the file needs longer` である。
head に `config/application.rb` があるときだけ、ヒントの最後に `, as a Rails app's first run in a new checkout can (it loads db/schema.rb)` が付く。
`--json` では名前が `env_not_passed` に並び、タイムアウトした行が無ければ空である。
`rails_app` は、head に `config/application.rb` があるとき true になる。

実行されるのは `*_test.rb`、`test_*.rb`、`*_spec.rb` である。
その名前が 1 つも無いときは、すべての `.rb` を実行する。
上限は 40 ファイル。
base で通り、head で失敗、エラー、またはタイムアウトになったテストが候補になる。
base でタイムアウトし、head で通らなかったテストも候補になる。
base は時間があれば通ったかもしれないので、後で述べるタイムアウトのルールがそれを除く。
`--reruns` は候補を head で繰り返す。
1 回でも結果が違えば `flaky` である。
比べるのは失敗メッセージの全体である。
比べる前に一時ディレクトリ直下の名前、オブジェクトのアドレス（`#<Class:0x00007f...>`）、日付つきの時刻（`created_at: "2026-11-04 19:02:03.212197000 +0000"`）を伏せるので、メッセージにある `Dir.mktmpdir` のパス、新しい無名クラス、レコードを保存した時刻は違いにならない。
日付だけなら伏せない。
再実行が同じ失敗かエラーで、例外のクラスも同じで、メッセージだけが違うときは、まだ食い違いとしない。
印字したレコードの中のランダムな ID がこれにあたる。
このときは base でもテストを `--reruns` 回実行し、毎回通れば行は候補のまま残り、`message_varies` タグが付く（`--json` では `message_varies: true` と `base_reruns`）。
base の再実行が一度でも通らなければ行は `flaky` になる。
再実行の行には、メッセージのうち変わった最初の行が出る。
メッセージだけが変わったときは、その前に `(same outcome, message differs)` が付き、base の再実行は `base rerun 1:` として続く。
テキストの報告は `flaky` の行の下に各再実行の結果を、行と同じく 300 文字で切って出し、JSON の行は `reruns` に持つ。
タイムアウトは再実行しない。

候補を `discarded` にするルールは 4 つある。
head での `LoadError`、どちらかの側でのタイムアウト、データベースが無いか届かないか、テーブルが無いことを示す head での Active Record のエラー（`NoDatabaseError`、`ConnectionNotEstablished`、`DatabaseConnectionError`、テーブルが無いときは `discard:no_table`）、そして diff が消したかシグネチャを書き換えた名前に対する `NameError`、`NoMethodError`、引数個数の `ArgumentError` である。
消えたクラスやモジュールも消えた名前に数える。
引数個数の `ArgumentError` とは `wrong number of arguments`、`missing keyword`、`unknown keyword`、`struct size differs`（メンバーより多くの値を渡した `Struct`）のことで、`assert_raises` や RSpec の `raise_error` が受け取って失敗にしたときも同じに扱う。
コードが意図して起こす `ArgumentError`（`qty must be > 0` のようなもの）は `reported` のまま残る。

同じリポジトリと同じテストなら、出力は同じバイトになる。
順序は固定で、テキストに時刻は無い。
メッセージの中の worktree の絶対パスの根は、`{worktree}/lib/cart.rb` の中でも `Dir.pwd` だけでも `{worktree}` と書き、バックトレースのフレームからは除く。
メッセージが `{worktree}/.jitcatch` のコピーを指すところは、`rerun:` の行と同じくテストのディレクトリを指すように書き換える。
リポジトリの中の `TESTS_DIR` `candidates/` なら `{worktree}/candidates/fixtures/a.json` と書き、リポジトリの外の `../catch/tests` なら `{worktree}/../catch/tests/fixtures/a.json` と書く。
テストの中のバックトレースのフレームも、`{worktree}/` を付けずに同じように `TESTS_DIR` を書く（`candidates/cart_test.rb` や `../catch/tests/cart_test.rb`）。
`run` の `--json` はそのパスを `tests_dir` に書き、`assess` はその下のフレームをテスト自身のものとして読む。
`__FILE__` のような相対の `.jitcatch/` はそのまま残す。
テストが比べる文字列と見分けられないからである。
ただし、読み込めなかったファイルについて Ruby が出すエラー報告の行頭の `.jitcatch/x_test.rb:2:in` は、`rerun:` の行と同じく `TESTS_DIR` の下の名前に書き換える。
`TESTS_DIR` を絶対パスで書くときは、`{worktree}/` を付けない。
Ruby 自身の prefix は `{ruby}/` と書く。

`assess:` の下の候補の行は、それぞれ `rerun:` の行で終わる。
`--json` のすべての行にも `rerun` がある。
これは、手元のチェックアウトでリポジトリの根からそのテスト 1 つだけを再実行するコマンドである。
候補のパスは、リポジトリのルートから届く形で書く。
`TESTS_DIR` がリポジトリの外にあっても、ルートからのパス（`../catch/tests/cart_test.rb`）になる。
そのため、出たとおりに実行でき、この行はどの手元のディレクトリも含まない。
ただし、ホームディレクトリの奥のチェックアウトから `/tmp` の下のディレクトリへのように、ルートからのパスが絶対パスより長くなるときは、この行と `require_relative` の警告は絶対パス（`/tmp/catch/cart_test.rb`）を出す。
`run` は各チェックアウトのルートに置いた `TESTS_DIR` の写しから候補を読み込む。
そのため、`TESTS_DIR` の外へ出る `require_relative` は、実行ではチェックアウトのファイルを指し、この行からは `TESTS_DIR` の隣のファイルを指す。
`TESTS_DIR` がルートの直下にない限り二つは食い違うので、そのとき `run` はその行と二つのファイルを `warning:` に出す（`a_test.rb:2 require_relative "../lib/a" loads lib/a.rb in the run but ../base/lib/a.rb from the rerun line`）。
メソッドやブロックの中の `require_relative` も数え、文字列リテラルの `File.join` はそれがつなぐパスとして読む。
`File.join(__dir__, "helper")` や式展開を含む文字列のように、ソースからパスが決まらないものは、`TESTS_DIR` がルートの直下にない限り、二つが同じファイルを読み込むかを jitcatch が確かめられないと `warning:` に出す。
リポジトリのコードは `require` とこの行の `-I` で読み込む。
この行はシェルで実行し、`--env` で渡した変数はそのシェルから来ているので、この行にも届く。
`DATABASE_URL` はパスワードを含むことがあり、報告はほかの人が読む場所に貼られるので、行には値を書かない。
`--env` で名前を渡したときは、各 `rerun:` 行の下の `rerun env:` 行がその名前と、実行のときに設定されていなかった名前を挙げる。
たとえば `rerun env: reads DATABASE_URL QUINT from your shell, as jitcatch run did; QUINT was unset, so the run used the code's own default` となる。
同じ名前が設定された場所でこの行を実行する。
`--number-database-url` が URL に番号を付けるのは実行の中だけなので、この行は自分のデータベースを使う。
たとえば `ruby -Ilib -I. -e 'require "rspec/core"; require "rspec/support/object_formatter"; RSpec::Core::RubyProject.instance_variable_set(:@project_root, Dir.pwd); RSpec::Support::ObjectFormatter.default_instance.max_formatted_output_length = nil; exit(RSpec::Core::Runner.run(ARGV))' candidates/cart_spec.rb:11` や `ruby -Ilib -I. candidates/cart_test.rb -n CartTest#test_total` で、head に `Gemfile` があれば `bundle exec` が前に付く。
`<file>#load` と `<file>#timeout` の行は、ファイル全体を再実行する。
Rails アプリのように head の根に `spec` があり、jitcatch を実行したチェックアウトが `jitcatch/rspec` を読み込めるとき、RSpec の行は `rspec -I. -r jitcatch/rspec candidates/cart_spec.rb:11` になる。
チェックアウトが読み込めるのは、クイックスタートのようにその `Gemfile` が jitcatch を挙げるとき、または `Gemfile` がなく、使っている Ruby に gem が入っているときである。
`jitcatch/rspec` は RSpec が表示するオブジェクトを 200 文字で切る設定を外すので、`raise_error` の行は受け取ったエラーを最後まで示す。
それ以外のとき、この行は上の例のように、実行と同じ起動のしかたで Ruby を動かし、これも切る設定を外す。
その起動がただの `rspec` でないのは、`rspec` が `spec/` を持ついちばん近い親ディレクトリの `lib/` を読み込みパスの先頭に置くからである。
そのため Rails アプリの `tmp/` の下にあるチェックアウトでは、アプリの `lib/` を読んでしまう。
この起動はそのディレクトリを作業ディレクトリに固定し、実行時のワークツリーでも同じようにする。
head の根に `spec` があれば、RSpec はもともとその根を見つける。
そのときこの行は、rspec-core の内部の状態を書き換えるただ一つの部分である固定（`RSpec::Core::RubyProject.instance_variable_set(:@project_root, Dir.pwd); `）を省く。

## Rails アプリ

Rails アプリの候補は、アプリ自身の spec と同じく `require "rails_helper"` で始まる RSpec のファイルか、`require "test/test_helper"` で始まる Minitest のファイルである。
候補はアプリのファクトリーとテスト用データベースを使える。
`context` はファクトリーをそれが作るクラスまでたどるので、`create(:loan)` は `Loan#initialize` を指す。

base と head はアプリを同時に起動する。
相対パスの SQLite（Rails の既定の `storage/test.sqlite3`）はワークツリーごとのファイルなので、2 つの側は出会わない。
PostgreSQL や MySQL のようなデータベースサーバーでは、テスト用データベースの名前が両方の側で同じで、それぞれの側がもう一方の実行中に自分の `db/schema.rb` を読み込む。
列を消す変更では、6 つの候補のうち 1 つから 6 つが、読み込みエラー（`bin/rails aborted!`）として `reported` になった。
jitcatch はチェックアウトごとに `TEST_ENV_NUMBER` を設定する。
これは parallel_tests が設定する変数である。
最初のワーカーの base と head には `1` と `2`、2 番目のワーカーには `3` と `4` を渡し、以下同じように続ける。
両方のリビジョンの `config/database.yml` がこの変数でテスト用データベースを名付けていれば、チェックアウトごとに別のデータベースを使い、同じ実行で `reported` は 0 になった。

```yaml
test:
  <<: *default
  database: app_test<%= ENV["TEST_ENV_NUMBER"] %>
```

最初の実行の前に、ワーカー 1 つにつき 2 つのデータベースを一度だけ作る。
`spec/rails_helper.rb`（または `test/test_helper.rb`）が `ActiveRecord::Migration.maintain_test_schema!` を呼ぶなら、スキーマは Rails が起動するときにそれぞれのリビジョンのものを読み込む。
呼ばないなら、`db:create` だけで作ったデータベースにはテーブルが無く、どの行もテーブルを見つけられない。
そこで `run --setup 'bin/rails db:create db:schema:load'` も渡し、それぞれの側に自分のスキーマを読み込ませる（後述）。

```sh
for n in 1 2; do RAILS_ENV=test TEST_ENV_NUMBER=$n bin/rails db:create; done
```

一度だけ作ったデータベースは、1 つのスキーマしか持たない。
`db/schema.rb`、`db/structure.sql`、`db/migrate/`（または 2 つ目のデータベースの `db/<name>_schema.rb`、`db/<name>_structure.sql`、`db/<name>_migrate/`）が変わると、列の無いデータベースの側は、コードではなくデータベースで失敗する。
知らない属性のせいで 500 を受け取るリクエストスペックがその例である。
そのとき `context` と `run` は `warning: head changes the database schema (db/migrate/20261106000000_add_notify.rb, db/schema.rb), so each side's test database must hold that side's schema, or a row can fail on the database and not on the code.` を出す。
head に `spec/rails_helper.rb`、`spec/spec_helper.rb`、`test/test_helper.rb` のどれかがあり、どれも `maintain_test_schema!` を呼ばないときは、警告はそのファイルを名指しし、`pass --setup 'bin/rails db:create db:schema:load' to jitcatch run` と続ける。
`--number-database-url` のときは、各側のデータベースも名指しする（`base app_test_wt1_1, head app_test_wt1_2`）。

`run --setup CMD` は、バンドルの確認のあと、どの候補よりも前に、各チェックアウトで `CMD` を `/bin/sh` で一度ずつ、1 つずつ走らせる。
`bin/rails db:create db:schema:load` は、まだない番号付きのデータベースを作り、その側のスキーマを読み込む。
`db:schema:load` だけでは、誰も作っていないデータベースで失敗する。
`db:prepare` は、自分で作ったデータベースに `db/seeds.rb` も読み込む。
`CMD` は、その側の `TEST_ENV_NUMBER`、番号付きの `DATABASE_URL`、`--env` で渡した変数を受け取る。
`--env RAILS_ENV` で別の値を渡さない限り `RAILS_ENV=test` も受け取るので、スキーマの読み込みが開発用のデータベースに届くことは無い。
報告は `setup CMD` を出し（`--json` では `setup` で、フラグが無ければ `null`）、スキーマの警告は `` `--setup` ran `CMD` in each checkout before the candidates. `` となる。
コマンドが失敗するか `--timeout` を過ぎると、実行は終了コード 3 で止まる。
標準出力は `jitcatch: --setup failed, so no test ran` で始まり、各側のコマンドと、その標準エラーの最後の行を示す。
その行がデータベースに接続を拒まれたこと (`Connection refused`、`could not connect to server`、`Can't connect to MySQL server`) を示すときは、シェルが設定していて `--env` が渡さなかったデータベースの変数 (`DATABASE_URL` とその `*_DATABASE_URL` の形、`DB_*`、`PG*`、`MYSQL_*`) も各側で示す。
たとえば `the database refused the connection, and jitcatch did not pass DB_PORT from your shell: add --env DB_PORT` となる (`--json` では `database_not_passed`)。
すべてのファイルが同じ理由で読み込めなかった実行も、同じように示す。
1 つのテスト用データベースを共有する 2 つの側は、それぞれのスキーマを持てないので、先にデータベースを分ける。

Rails アプリで head が 500 を返した報告行には、`hint: head answered 500, and a Rails app writes the error behind it to log/test.log; run the row's rerun line and read that log` のヒントが付く。
チェックアウトは実行の終わりに消えるので、そのログも残らない。

head のデータベースが無いときは、その行は `discard:no_database` になり、テーブルが無いときは `discard:no_table` になる。
`database.yml` がこの変数を使っていないことは、`run` が候補を動かす前に見つける。
`run` は各側の `config/database.yml` を、その側の `TEST_ENV_NUMBER` と、`--env` で渡した `DATABASE_URL` があればそれも使って、Active Record と同じように読む。
base と head がサーバー上の 1 つのデータベース、または絶対パスの 1 つの SQLite ファイルを指すとき、`--workers` の値にかかわらず、`--serial` と同じく一度に 1 つのプロセスだけを動かす。
そのときテキストの報告は `serial` と次の 2 行を出す。

```text
warning: base and head use one test database, lending_test, so jitcatch ran one process at a time; that changes how long the run takes, not its results.
warning: To run them at once, end the test database name in config/database.yml with <%= ENV["TEST_ENV_NUMBER"] %> and create the numbered databases: for n in 1 2; do RAILS_ENV=test TEST_ENV_NUMBER=$n bin/rails db:create; done. This helps only when BASE and HEAD both have that line.
```

過去のコミットの `database.yml` は変えられないので、そのコミットどうしでは 1 つずつ動かす実行のままでよい。
`--env DATABASE_URL` を渡し、その URL がサーバー上のデータベースを指すときは、2 行目は代わりに `--number-database-url` を挙げる。
Rails はデータベース名を含む `DATABASE_URL` を `database.yml` の `database:` より優先するので、`database:` に番号を付けても分かれないからである。
`postgresql://localhost` のようにデータベース名を含まない URL は `database.yml` の `database:` を使うので、2 行目は上と同じになる。
`sqlite3:/srv/app/wt1.sqlite3` のように絶対パスの SQLite の URL は両方のチェックアウトで 1 つのファイルを指し、このフラグはファイルには番号を付けない。
そのため 2 行目は `give DATABASE_URL a relative path, as sqlite3:storage/test.sqlite3, so each checkout opens a file under its own root` と言う。

`--number-database-url` は、ワークツリーごとに自分の `DATABASE_URL` を渡すアプリに合う。
たとえば git が無視する `.env.test.local` から渡していて、チェックアウトにはそのファイルがない場合である。
ワークツリーの URL を `--env DATABASE_URL` で渡し、このフラグを付ける。
すると各チェックアウトは URL のデータベース名に自分の `TEST_ENV_NUMBER` を足すので、`postgresql://localhost/app_test_wt1` は base では `app_test_wt1_1`、head では `app_test_wt1_2` になり、ほかのワークツリーのものとも分かれ、どのコミットの `database.yml` も変わらない。
報告は URL の残りを除いた名前を `numbered_databases app_test_wt1_1 app_test_wt1_2` と出す（`--json` では `numbered_databases`）。
これらは同じサーバーに一度だけ作る。
たとえば `for n in 1 2; do DATABASE_URL=postgresql://localhost/app_test_wt1_$n RAILS_ENV=test bin/rails db:create; done` とする。
テストヘルパーが `ActiveRecord::Migration.maintain_test_schema!` を呼ばないなら、`--setup 'bin/rails db:create db:schema:load'` も渡し、それぞれの側に自分のスキーマを読み込ませる。
このフラグを付けて `--env DATABASE_URL` を渡さないとき、または URL のパスがサーバー上のデータベースを指さないとき、`run` は何を変えるかを言って 1 で終わる。
SQLite の URL なら、フラグの代わりに相対パスにするよう言う。
`Rails.application` を呼ぶもののように、起動したアプリの中でしか読めない `database.yml` からは答えが出ないので、実行は本来のプロセス数のまま進む。
PostgreSQL 16 を使うサンプルアプリで `db/schema.rb` も変える変更では、6 つのファイルが、ロードアベレージ 11 から 18 では 1 つずつで 40 秒から 50 秒、番号付きのデータベースで 18 秒、ロードアベレージ 2 ではそれぞれ 32 秒と 9 秒かかった。
1 つのデータベースを共有したまま `--workers 3` で動かすと、2 回のうち 1 回、変更が原因でない `loan_spec.rb#load` の行が報告された。
この確認が入る前は、1 つの例を持つ 6 つのファイルに `--serial` で 34 秒、番号付きのデータベースで 6 秒から 10 秒かかった。

それぞれのチェックアウトには、git が追跡するファイルしか無い。
認証情報を読むイニシャライザーは、`config/master.key` が無いのでそこで失敗する。
鍵は `RAILS_MASTER_KEY=$(cat config/master.key) jitcatch run --env RAILS_MASTER_KEY BASE HEAD TESTS_DIR` のように渡す。

ファイルごとに、それぞれの側でアプリを 1 回起動する。
サンプルアプリ（4 CPU）では、example が 1 つずつの 6 ファイルに 9.8 秒、同じ 6 つの example を 1 ファイルにまとめると 1.9 秒かかった。
bootsnap のキャッシュは、チェックアウトごとに空から始まる。
1 ファイルでは bootsnap ありで 3.7 秒、`--env DISABLE_BOOTSNAP` で `DISABLE_BOOTSNAP=1` を渡すと 2.5 秒だった。
6 ファイルでは bootsnap ありで 8.0 秒、なしで 9.8 秒だった。

### 変わった値を読むコード

変更は、名前で呼ばないコードにも効く。
`to_param` は、route helper がそのレコードに作る URL すべてに届く。
`default_scope` はそのモデルへのクエリすべてに、定数はそれを埋め込んだ SQL に、カラムのデフォルト値はそれを省いた `create` すべてに届く。
こうした箇所は呼び出し元ではないので、`callsites:` には出ない。
`context` はそれを `readers:` に、変わった値ごとに 1 ブロックで出す。
値はメソッド、scope、`default_scope`、定数、コールバック、バリデーション、`attribute` か `db/schema.rb` のカラムのデフォルト値、`config/` の中の `config.` の設定。
`HEAD` の `app/`、`config/`、`lib/`、`db/schema.rb` を git から読み、チェックアウトは読まない。
その中の ERB テンプレートは、行を保ったまま Ruby として読む。
テンプレートの中の呼び出しも呼び出し元なので、ビューが名前で呼ぶメソッドは、そのビューを `readers:` ではなく `callsites:` に出す。

4 ファイルの履歴:

```text
config/routes.rb                         resources :branches do; resources :closures, only: :index; end
app/controllers/closures_controller.rb   before_action :set_branch ... @branch = Branch.find(params[:branch_id])
app/views/branches/show.html.erb         <%= link_to "Closures", branch_closures_path(@branch) %>
app/models/branch.rb (head adds)         def to_param; code; end
```

`context base HEAD` はこう出す:

```text
    callsites: (none by name; 1 under readers:)
```

```text
readers: 1 for 1 changed value
  Branch#to_param (added) method m01 aac7821:app/models/branch.rb:4 readers=1
    100 route_param_mismatch aac7821:app/views/branches/show.html.erb:2
      rank: the URL value and the lookup now disagree
      why: @branch goes through Branch#to_param (now `code`) into params[:branch_id]; ClosuresController#index reads params[:branch_id] by id (Branch.find(params[:branch_id]), app/controllers/closures_controller.rb:11)
      test: Render app/views/branches/show.html.erb:2 with a Branch whose to_param differs from its id, follow the URL branch_closures_path(@branch) builds, and check ClosuresController#index finds that same Branch.
  not seen: receivers named unlike their model (`x = Branch.first; link_to x`); dispatch names built at run time from data outside the source (a DB column, a request param); routes drawn by `draw`, loops, or concerns; `to_param` reached through a gem's helper; serializers, jbuilder, and other template languages than ERB; callbacks and validations added by concerns or gems; config read through ENV or a YAML file at boot
```

行は、場所(`git show` に渡せる `commit:path:line`)、値の読み方(`mechanism`)、スコア、`rank:`(そのスコアの理由)、`why:`(ソースに書いてあること)、`also:`(同じ値を同じ読み方で読む別の場所)、`test:`(テストで確かめること)を持つ。
`note:` は、変更そのものが編集した行にある読み手に付く。
行はスコアの高い順に、全部で最大 10 行出る。
1 行目が残りの数を数え、`--all-readers` はテキストでも `--json` でも全行を出す。
メソッドの `callsites:` にすでにある行と、定数の `read_by:` にすでにあるメソッドの中のただの読み出しは出さない。
`not seen:` は、見えないものを挙げる。
レコードのモデルは変数名かメソッド名(`@branch`、`home_branch`、`branches`)で決めるので、`x = Branch.first; link_to x` は出ない。
`app/`、`config/routes.rb`、`config/application.rb` のどれもない履歴 (gem など) では、モデルもルートもテンプレートもないので、どの Ruby にもある二つだけを挙げる。
