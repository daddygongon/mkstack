# frozen_string_literal: true

require "fileutils"
require "stringio"
require "test_helper"
require "tmpdir"

describe Mkstack::Sync do
  def publication_fixture
    skip "rsyncが見つかりません" unless system("rsync", "--version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |directory|
      root = File.join(directory, "private")
      public_dir = File.join(directory, "public")
      FileUtils.mkdir_p([root, public_dir])
      config = {
        public_repository_dir: "../public",
        year: 2026,
        lecture: "demo",
        server_info: { server_url: "https://example.test/Lectures", server_ssh_path: "host:/srv" }
      }
      yield root, public_dir, config
    end
  end

  it "各directoryの.rsync_filterをdir-merge ruleとして読み込む" do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "section"))
      File.write(File.join(root, "section", ".rsync_filter"), "- private.txt\n")
      commands = []
      sync = Mkstack::Sync.new(
        root: root,
        config: { public_repository_dir: File.join(root, "public"), shared_dirs: [] },
        dry_run: true,
        output: StringIO.new
      )
      sync.define_singleton_method(:system) do |*command, **options|
        commands << [command, options]
        true
      end

      sync.public_repository

      _(commands.length).must_equal 1
      command, options = commands.first
      _(command).must_include "--filter=dir-merge .rsync_filter"
      _(command).wont_include "--filter=merge .rsync_filter"
      _(options).must_equal({ chdir: root })
    end
  end

  it "Markdown公開では選別，変換，更新先への反映を分ける" do
    pandoc = ENV.fetch("PANDOC", "pandoc")
    skip "Pandocが見つかりません" unless system(pandoc, "--version", out: File::NULL, err: File::NULL)

    publication_fixture do |root, public_dir, config|
      FileUtils.mkdir_p(File.join(root, "course", "deep"))
      File.write(File.join(root, "course", "deep", "readme.org"), "* New lesson\n")
      File.write(File.join(root, "manual.org"), "* Authoring copy\n")
      File.write(File.join(root, "manual.md"), "# Handwritten\n")
      File.write(File.join(root, "hidden_notes.org"), "* Private\n")
      File.write(File.join(root, "skipped.org"), "* Filtered\n")
      File.write(File.join(root, ".rsync_filter_md"), "- /skipped.org\n")
      File.write(File.join(root, ".rsync_filter"), "+ hidden_notes.org\n")
      File.write(File.join(root, ".hc_config.yaml"), "---\n:server_info: sensitive\n")
      FileUtils.mkdir_p(File.join(public_dir, ".git"))
      File.write(File.join(public_dir, ".git", "keep"), "metadata")
      File.write(File.join(public_dir, "stale.org"), "* Stale\n")

      dry_run = Mkstack::Sync.new(root: root, config: config, dry_run: true, output: StringIO.new)
      dry_run.public_repository(markdown: true)
      _(File.exist?(File.join(public_dir, "stale.org"))).must_equal true
      _(File.exist?(File.join(public_dir, "manual.md"))).must_equal false

      sync = Mkstack::Sync.new(root: root, config: config, output: StringIO.new)
      sync.public_repository(markdown: true)
      _(File.read(File.join(public_dir, "course", "deep", "readme.md"))).must_include "New lesson"
      _(File.read(File.join(public_dir, "manual.md"))).must_equal "# Handwritten\n"
      _(File.read(File.join(public_dir, ".git", "keep"))).must_equal "metadata"
      _(Mkstack::Configuration.new(public_dir).load).must_equal(source_format: "markdown")
      _(Dir.glob("**/*.org", File::FNM_DOTMATCH, base: public_dir)).must_be_empty
      _(File.exist?(File.join(public_dir, "hidden_notes.md"))).must_equal false
      _(File.exist?(File.join(public_dir, "skipped.md"))).must_equal false
      _(File.exist?(File.join(root, "course", "deep", "readme.org"))).must_equal true
      _(File.exist?(File.join(root, "course", "deep", "readme.md"))).must_equal false
    end
  end

  it "Web公開は確認済みの公開ツリーに対応するOrgだけを補う" do
    publication_fixture do |root, public_dir, config|
      %w[lesson private_notes unpublished hidden_notes].each do |name|
        File.write(File.join(root, "#{name}.org"), "* #{name}\n")
      end
      File.write(File.join(root, ".rsync_filter_md"), "- /private_notes.org\n")
      %w[lesson private_notes hidden_notes].each do |name|
        File.write(File.join(public_dir, "#{name}.md"), "# #{name}\n")
      end
      File.write(File.join(public_dir, "canvas.html"), "public html")
      sync = Mkstack::Sync.new(root: root, config: config, dry_run: true, output: StringIO.new)
      sent = nil
      sync.define_singleton_method(:system) do |*command, chdir:|
        if command.include?("--rsh=ssh")
          sent = [command, Dir.children(chdir).sort]
          true
        else
          Kernel.system(*command, chdir: chdir)
        end
      end

      _(sync.server(with_org: true)).must_equal "https://example.test/Lectures/2026/demo/canvas.html"
      command, files = sent
      _(command).must_include "--dry-run"
      _(command.last).must_equal "host:/srv/Lectures/2026/demo/"
      _(files).must_equal %w[canvas.html lesson.md lesson.org private_notes.md]
      _(File.exist?(File.join(public_dir, "lesson.org"))).must_equal false
    end
  end
end
