# Mkstack

`mkstack`は，stack directoryを生成・管理するためのRuby製CLIです．将来は
`hc mkstack`サブコマンドから利用できる，独立したgemとして開発します．

現在はBundlerが生成したscaffoldを基礎に，旧`c0_mk_stack_dir`の機能を
テスト駆動で段階的に移植する準備段階です．旧実装と文書の固定スナップショットは
`docs/archive/c0_mk_stack_dir/`に保存しています．開発判断と作業履歴は
`docs/readme_mk_mkstack.org`を参照してください．

動作にはRuby 3.0.2以上が必要です．

## Installation

TODO: Replace `UPDATE_WITH_YOUR_GEM_NAME_IMMEDIATELY_AFTER_RELEASE_TO_RUBYGEMS_ORG` with your gem name right after releasing it to RubyGems.org. Please do not do it earlier due to security reasons. Alternatively, replace this section with instructions to install your gem from git if you don't plan to release to RubyGems.org.

Install the gem and add to the application's Gemfile by executing:

```bash
bundle add UPDATE_WITH_YOUR_GEM_NAME_IMMEDIATELY_AFTER_RELEASE_TO_RUBYGEMS_ORG
```

If bundler is not being used to manage dependencies, install the gem by executing:

```bash
gem install UPDATE_WITH_YOUR_GEM_NAME_IMMEDIATELY_AFTER_RELEASE_TO_RUBYGEMS_ORG
```

## Usage

Thorを使ったCLIとして，旧Rake taskと同名のsubcommandを提供します．

```bash
bundle exec exe/mkstack help
bundle exec exe/mkstack kick_off
bundle exec exe/mkstack mkdir c1_new_section
bundle exec exe/mkstack mk_light_table -L 3
bundle exec exe/mkstack mk_link
bundle exec exe/mkstack dark_mode_images readme.html
bundle exec exe/mkstack mk_canvas help
bundle exec exe/mkstack mk_canvas export -L 2
bundle exec exe/mkstack mk_canvas export -G './d*_*/readme.org'
bundle exec exe/mkstack mk_canvas graph -L 2
bundle exec exe/mkstack mk_canvas layout -L 2
bundle exec exe/mkstack mk_canvas render -L 2
bundle exec exe/mkstack mk_canvas view
bundle exec exe/mkstack mk_canvas build -L 2 --open
bundle exec exe/mkstack mk_canvas build -L 2 --yes
bundle exec exe/mkstack sync_styles --dry-run
bundle exec exe/mkstack rsync_public --dry-run
bundle exec exe/mkstack push dry_run
```

`mk_canvas`は`.hc_config.yaml`の`source_format`を参照し，対象階層のOrgまたは
Markdown fileについて次を順に行います．

`mk_canvas export`で`-G`を指定すると，`-C`の対象directoryを基準にsource文書を
globで選択できます．この場合，source文書の探索では`-G`が`-L`より優先されます．
shellによる事前展開を避けるため，globは引用符で囲んでください．

1. `prev`／`up`／`next` buttonを更新し，OrgはEmacs，MarkdownはPandocでHTMLへexportする
2. source／HTMLのdirectory階層から`.semi_lattice/dir_node_edge.yaml`を生成する
3. `hc view -n`でnodeを配置し，`.semi_lattice/semi_lattice.yaml`を生成する
4. `semi_lattice.yaml`から`canvas.html`を生成する

各subcommandは独立しており，前段階を自動実行しません．`export`は1，`graph`は2，
`layout`は3，`render`は4だけを実行し，`view`は生成済みcanvasを`hc view`で
表示します．必要な入力がない場合は，先に実行すべきcommandを表示して終了します．

`build`では各工程の前に次のように確認します．

```text
export: source文書からHTMLファイルを生成しますか？ y(es)/n(o)/a(bort): (y)
```

`y`または`yes`で実行，`n`または`no`でその工程だけをskip，`a`または`abort`で
build全体を中断します．Enterだけならdefaultの`y`になります．CIなどの非対話実行では
`-y`／`--yes`を指定すると，質問せず1から4までを実行します．`--open`を付けた場合は，
完了後に`view`も実行します．

`mk_canvas`だけを指定した場合は`build`として扱います．旧command名の
`refresh_html`，`prepare`，`all`は提供していません．

`mk_link`も`.hc_config.yaml`の`source_format`を参照します．Org projectでは
`[[file:...][prev_button]]`形式を更新してEmacsでHTMLへ変換し，Markdown projectでは
`[prev_button](...)`形式を更新してPandocでHTMLへ変換します．リンク順には
`.semi_lattice/semi_lattice.yaml`のnode順を使用します．

`dark_mode_images HTML_FILE`は，書き出し済みのHTMLファイル1件を更新します．
HTMLからの相対パスが `./deck/deck.002.png` の画像に対し，
`./deck_dark/deck_dark.002.png` があればダークモード用の `picture` 要素を追加します．
対象HTMLの相対パスは現在のディレクトリ，または `-C` で指定したディレクトリを基準にします．

### 共通CSSの同期

`mkstack sync_styles` は，mkstack同梱の共通CSSを登録済みのHyperCardディレクトリへ同期します．
同期先の一覧はPCごとに `~/.config/mkstack/sync_styles.yaml` に置きます．
`--config PATH` で別の設定ファイルを指定できます．

```yaml
targets:
  - path: ~/Desktop/lecture_26f/multi_scale/**
    layout: hidden
  - path: ~/al_110_ortho/docs
    layout: docs
    wrapper_dirs:
      - s0_abstract
```

`hidden` はドット付きのCSS名を使い，`docs` はドットなしのCSS名と節用のリンクボタンCSSを使います．
末尾が `/**` の同期先では，`*readme*.org`，`*readme*.md`，`*canvas*.html`
のいずれかを持つディレクトリが対象になります．相対パスは設定ファイルの位置が基準です．
旧 `sync_styles.yaml` から移行する場合，`targets` を引き継ぎ，`source_dir: bin/templates`
を省くと同梱のCSSが使われます．独自の原本を使う場合は `source_dir` にその場所を指定します．

`mkstack sync_styles --dry-run` で更新予定を確認し，`mkstack sync_styles` で反映します．

`mkstack -h`，`mkstack -T`でtop-levelのsubcommand一覧を，
`mkstack mk_canvas -h`で`mk_canvas`のsubcommand一覧を表示できます．
`mkstack mk_light_table --help`や`mkstack mk_canvas graph -h`のように，
個別commandの末尾へ`-h`／`--help`を付けると，optionの意味と使用例を含む詳細helpを表示できます．
別の作業directoryを対象にする場合は，共通option `-C PATH`を指定します．

`kick_off`は`.hc_config.yaml`をdummy値で生成します．通常は
`:source_format: org`となり，従来どおりOrg baseで開始します．Markdown baseで
開始する場合は次のように明示します．

```bash
mkstack kick_off --markdown
```

この場合は`:source_format: markdown`を設定し，project rootへ`readme.md`，画像，
CSS，rsync filterを配置します．生成後に，実際の講義名，HTML file名，公開先path，
server URLへ編集してください．既存の`.hc_config.yaml`は上書きしません．

以後の`mkdir`は最寄りの`.hc_config.yaml`にある`source_format`を参照します．
Markdown projectでは`readme.md`，Org projectでは`readme.org`と，それぞれに必要な
画像，CSS，rsync filterを新しいdirectoryへ配置します．設定キーがない旧projectは
Org projectとして扱います．MarkdownをHTMLへ変換するには次を実行します．

```bash
mkstack md_export -L 2
```

Org fileを同じdirectoryのMarkdownへ一括変換するには`org2md`を使います．
Orgのタイトル，著者，言語，スタイルシートは，Markdown冒頭のYAML front matterの
`title:`，`author:`，`lang:`，`css:`へ引き継ぎます．
Org原本は残り，既存のMarkdownはskipされます．上書きする場合だけ`--force`を指定します．
正常終了時は，対象directoryから親へ遡って最寄りの`.hc_config.yaml`を探し，
見つかった場合は`:source_format: markdown`を設定します．

```bash
mkstack org2md -C ../multi_scale_md -L 3
mkstack org2md -C ../multi_scale_md -L 3 --force
```

`mk_canvas`，`mkdir`，`mk_light_table`，`mk_link`は，起動したdirectoryを基準に
相対pathを解決します．`-C PATH`を指定した場合は，そのdirectoryが基準です．
`mk_light_table`と`mk_link`は親directoryの`.hc_config.yaml`を設定として読みますが，
生成・編集対象は起動directoryのままです．

`kick_off`，`rsync_public`，`push`は，現在directoryから親へ遡って最も近い
`.hc_config.yaml`を探し，その所在directoryを対象に実行します．設定fileがない状態の
`kick_off`だけは，起動directoryへ新しい`.hc_config.yaml`を作成します．
`rsync_public`と`push`は設定fileが見つからない場合，自動生成せず終了します．

```bash
mkstack rsync_public --markdown --dry-run
mkstack rsync_public --markdown
mkstack push --with-org --dry-run
mkstack push --with-org
```

`rsync_public --markdown`は公開対象を一時directoryに集めてからPandocで変換し，
Orgを除いた結果を設定済みの`public_repository_dir`に同期します．既存のMarkdownは優先し，
HTMLや画像はコピーします．`hidden_*`，`.git`，作業用設定などは除外し，
通常の`.rsync_filter`と，あれば公開用の`.rsync_filter_md`を適用します．
公開用directoryはprojectの外に置きます．同期時には公開先だけにあるfileを削除し，
公開先の`.git`は保持します．

`push --with-org`は公開用directoryを土台に，対応するMarkdownがある公開対象の
Org原本を現在のprojectから補い，一時directoryからWebへ同期します．
原本の更新後は，先に`rsync_public --markdown`で対応するMarkdownを更新してください．
どちらのオプションも一時directory内では準備を実行し，`--dry-run`は最後の同期差分を表示します．

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake test` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

testを実行するmachineでは，clone後にdevelopment dependencyを導入してください．

```bash
bin/setup
bundle exec rake test
```

`minitest-reporters`はtest出力専用で，配布gemのruntime dependencyではありません．
未導入の場合も標準Minitest reporterでtestを継続しますが，rich color表示を使うには
`bundle install`を実行してください．gemとして利用するだけの場合は導入不要です．

Production code and tests use matching paths. For example,
`lib/mkstack/version.rb` is tested by `test/mkstack/version_test.rb`.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and the created tag, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/[USERNAME]/mkstack. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [code of conduct](https://github.com/[USERNAME]/mkstack/blob/main/CODE_OF_CONDUCT.md).

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Code of Conduct

Everyone interacting in the Mkstack project's codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](https://github.com/[USERNAME]/mkstack/blob/main/CODE_OF_CONDUCT.md).
# mkstack
