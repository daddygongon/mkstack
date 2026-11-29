# frozen_string_literal: true

require "fileutils"
require "stringio"
require "test_helper"
require "tmpdir"
require "yaml"

describe Mkstack::OrgToMarkdownConverter do
  def fake_runner(calls)
    lambda do |command, root|
      calls << command
      destination = command.fetch(command.index("--output") + 1)
      source = command.last
      body = File.read(File.join(root, source)).sub(/^\* /, "# ")
      File.write(File.join(root, destination), body)
      true
    end
  end

  it "Org fileを同じdirectoryのMarkdownへ一括変換する" do
    Dir.mktmpdir do |directory|
      FileUtils.mkdir_p(File.join(directory, "c1"))
      File.write(File.join(directory, "readme.org"), "* Root\n")
      File.write(File.join(directory, "c1", "topic.org"), "* Topic\n")
      calls = []
      output = StringIO.new

      result = Mkstack::OrgToMarkdownConverter.new(
        root: directory,
        max_level: 2,
        pandoc: "fake-pandoc",
        output: output,
        command_runner: fake_runner(calls)
      ).call

      _(result).must_equal(
        "c1/topic.org" => "c1/topic.md",
        "readme.org" => "readme.md"
      )
      calls.each do |command|
        _(command.first).must_equal "fake-pandoc"
        _(command).must_include "--from=org"
        _(command).must_include "--to=gfm"
        _(command).must_include "--standalone"
        _(command).must_include "--wrap=none"
      end
      _(File.read(File.join(directory, "readme.md"))).must_equal "# Root\n"
      _(File.read(File.join(directory, "readme.org"))).must_equal "* Root\n"
      _(output.string).must_include "readme.org -> readme.md"
    end
  end

  it "既存のMarkdownはskipする" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "readme.org"), "* New\n")
      File.write(File.join(directory, "readme.md"), "# Existing\n")
      calls = []
      output = StringIO.new

      result = Mkstack::OrgToMarkdownConverter.new(
        root: directory,
        output: output,
        command_runner: fake_runner(calls)
      ).call

      _(result).must_equal("readme.org" => nil)
      _(calls).must_be_empty
      _(File.read(File.join(directory, "readme.md"))).must_equal "# Existing\n"
      _(output.string).must_include "既存fileをスキップしました: readme.md"
    end
  end

  it "OrgのメタデータとスタイルシートをMarkdown経由でHTMLへ引き継ぐ" do
    pandoc = ENV.fetch("PANDOC", "pandoc")
    skip "Pandocが見つかりません" unless system(pandoc, "--version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "readme.org"), <<~ORG)
        #+TITLE: 講義案内
        #+AUTHOR: Shigeto R. Nishitani
        #+LANGUAGE: jp
        #+HTML_HEAD: <link href=".style_w_link_button.css" rel="stylesheet" />
        #+OPTIONS: ^:{}

        [[file:../readme.html][prev_button]]

        * 本文
      ORG
      output = StringIO.new

      Mkstack::OrgToMarkdownConverter.new(root: directory, pandoc: pandoc, output: output).call
      markdown = File.read(File.join(directory, "readme.md"))
      header = markdown[/\A---\n(.*?)^---\n/m, 1]
      _(YAML.safe_load(header)).must_equal(
        "title" => "講義案内", "author" => "Shigeto R. Nishitani",
        "lang" => "ja", "css" => ".style_w_link_button.css"
      )

      Mkstack::MarkdownExporter.new(root: directory, pandoc: pandoc, output: output).call
      html = File.read(File.join(directory, "readme.html"))
      _(html).must_match(/<html\b[^>]*\s+lang="ja"/)
      _(html.scan('href=".style_w_link_button.css"').size).must_equal 1
      _(html).must_include '<a href="../readme.html">prev_button</a>'
    end
  end

  it "force指定時は既存のMarkdownを上書きする" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "readme.org"), "* New\n")
      File.write(File.join(directory, "readme.md"), "# Existing\n")
      calls = []

      Mkstack::OrgToMarkdownConverter.new(
        root: directory,
        force: true,
        command_runner: fake_runner(calls)
      ).call

      _(calls.length).must_equal 1
      _(File.read(File.join(directory, "readme.md"))).must_equal "# New\n"
    end
  end

  it "Org fileがなければ変換を中止する" do
    Dir.mktmpdir do |directory|
      converter = Mkstack::OrgToMarkdownConverter.new(root: directory, command_runner: ->(*) { true })

      error = _ { converter.call }.must_raise Mkstack::Error

      _(error.message).must_include "Org file"
    end
  end

  it "LEVELより深いOrg fileは対象にしない" do
    Dir.mktmpdir do |directory|
      FileUtils.mkdir_p(File.join(directory, "c1", "c2"))
      File.write(File.join(directory, "readme.org"), "* Root\n")
      File.write(File.join(directory, "c1", "topic.org"), "* Topic\n")
      File.write(File.join(directory, "c1", "c2", "deep.org"), "* Deep\n")
      calls = []

      Mkstack::OrgToMarkdownConverter.new(
        root: directory,
        max_level: 2,
        command_runner: fake_runner(calls)
      ).call

      _(calls.map(&:last)).must_equal ["c1/topic.org", "readme.org"]
      _(File.exist?(File.join(directory, "c1", "c2", "deep.md"))).must_equal false
    end
  end
end
