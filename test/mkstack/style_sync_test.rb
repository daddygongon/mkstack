# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe "mkstack sync_styles" do
  it "ドット付きCSS，docs用CSS，節用CSSを同期し，dry-runと再実行に対応する" do
    Dir.mktmpdir do |directory|
      config_dir = File.join(directory, "config")
      cards = File.join(directory, "cards")
      markdown_card = File.join(cards, "chapter")
      hidden_card = File.join(cards, ".hidden")
      scratch = File.join(cards, "scratch")
      docs = File.join(directory, "docs")
      section = File.join(docs, "section")
      FileUtils.mkdir_p([config_dir, markdown_card, hidden_card, scratch, section])
      FileUtils.touch(File.join(cards, "readme.org"))
      FileUtils.touch(File.join(markdown_card, "readme.md"))
      FileUtils.touch(File.join(hidden_card, "readme.org"))
      File.symlink(markdown_card, File.join(cards, "linked"))
      File.write(File.join(markdown_card, ".style.css"), "old")
      File.write(File.join(markdown_card, ".style_for_image_content.css"), "custom")
      File.write(File.join(config_dir, "sync_styles.yaml"), <<~YAML)
        targets:
          - path: ../cards/**
          - path: ../docs
            layout: docs
            wrapper_dirs: [section]
      YAML

      args = ["sync_styles", "-C", directory, "--config", "config/sync_styles.yaml"]
      output, = capture_io { Mkstack::CLI.start(args + ["--dry-run"]) }
      _(output).must_include "would update #{File.join(section, 'style_w_link_button.css')}"
      _(output).wont_include File.join(cards, "linked")
      _(File.read(File.join(markdown_card, ".style.css"))).must_equal "old"
      _(File.exist?(File.join(docs, "theme.css"))).must_equal false

      capture_io { Mkstack::CLI.start(args) }
      [cards, markdown_card].each do |card|
        Mkstack::StyleSync::CSS_NAMES.each do |name|
          _(File.binread(File.join(card, name))).must_equal File.binread(Mkstack.template_path(name))
        end
      end
      _(File.read(File.join(markdown_card, ".style_for_image_content.css"))).must_equal "custom"
      _(File.exist?(File.join(hidden_card, ".style.css"))).must_equal false
      _(File.exist?(File.join(scratch, ".style.css"))).must_equal false
      _(File.read(File.join(docs, "style.css"))).must_include '@import url("./theme.css");'
      _(File.read(File.join(docs, "style_w_link_button.css"))).must_include '@import url("./style.css");'
      _(File.read(File.join(section, "style_w_link_button.css"))).must_include '@import url("../style.css");'

      output, = capture_io { Mkstack::CLI.start(args) }
      _(output.lines.size).must_equal 10
      _(output.lines.all? { |line| line.start_with?("same ") }).must_equal true
    end
  end

  it "同期先の設定が無効なら先頭の有効な同期先にも書き込まない" do
    Dir.mktmpdir do |directory|
      config = File.join(directory, "sync_styles.yaml")
      File.write(config, "targets:\n  - path: .\n  - path: missing\n")

      error = _ { Mkstack::CLI.start(["sync_styles", "--config", config]) }.must_raise Mkstack::Error
      _(error.message).must_include "missing"
      _(File.exist?(File.join(directory, ".style.css"))).must_equal false
    end
  end
end
