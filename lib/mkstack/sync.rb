# frozen_string_literal: true

require "fileutils"
require "find"
require "pathname"
require "tmpdir"

module Mkstack
  class Sync
    OPTIONS = %w[-F -av --delete --itemize-changes --no-links].freeze
    EXCLUDES = %w[.venv/ venv/ env/ .env/ __pycache__/ .git/].freeze
    STAGE_OPTIONS = %w[-rpt --no-links --no-devices --no-specials].freeze
    PUBLIC_EXCLUDES = (EXCLUDES + %w[
      .git hidden_* .gitmodules .env .env.* .envrc .DS_Store *~ .hyper_card/
      .hc_config.yaml .rsync_filter .rsync_filter_md .rsync-filter
    ]).freeze
    RELEASE_OPTIONS = %w[--delete --checksum --omit-dir-times --itemize-changes --exclude=.git].freeze

    def initialize(root:, config:, dry_run: false, output: $stdout)
      @root = File.expand_path(root)
      @config = config
      @dry_run = dry_run
      @output = output
    end

    def public_repository(markdown: false)
      return markdown_repository if markdown

      shared_paths = shared_directories(@config[:shared_dirs])
      target = File.expand_path(@config.fetch(:public_repository_dir), @root)
      directory(@root, target, extra_options: shared_paths.map { |path| "--exclude=/#{path}" })

      shared_paths.each do |relative_path|
        source = File.join(@root, relative_path)
        unless File.symlink?(source) && File.directory?(source)
          raise Error, "shared directoryはdirectory symlinkである必要があります: #{source}"
        end

        shared_target = File.join(target, relative_path)
        @output.puts "Sync shared directory: #{source} -> #{shared_target}"
        directory(source, shared_target)
      end
    end

    def server(with_org: false)
      public_dir = File.expand_path(@config.fetch(:public_repository_dir), @root)
      raise Error, "公開用directoryがありません: #{public_dir}" unless File.directory?(public_dir)

      info = @config.fetch(:server_info, {})
      server_url = info.fetch(:server_url, "https://ist.ksc.kwansei.ac.jp/~nishitani/Lectures")
      server_path = info.fetch(:server_ssh_path, "nishitani@ist.ksc.kwansei.ac.jp:~/public_html")
      website_root = File.basename(server_url.sub(%r{/+\z}, ""))
      target = File.join(server_path, website_root, @config.fetch(:year).to_s, lecture)

      @output.puts "rsync from #{public_dir}\n to #{target}"
      if with_org
        web_release(public_dir, target)
      else
        directory(public_dir, target, remote: true)
      end

      File.join(server_url, @config.fetch(:year).to_s, lecture, "canvas.html")
    end

    private

    def markdown_repository
      target = File.expand_path(@config.fetch(:public_repository_dir), @root)
      validate_release_target!(target)
      Dir.mktmpdir("mkstack-public-") do |stage|
        stage_project(stage, target)
        convert_public_org(stage)

        config_path = File.join(stage, Configuration::FILE_NAME)
        File.write(config_path, "---\n:source_format: markdown\n")
        File.utime(Time.at(0), Time.at(0), config_path)
        release(stage, target)
      end
    end

    def convert_public_org(stage)
      sources = org_files(stage)
      return if sources.empty?

      converter = OrgToMarkdownConverter.new(root: stage, output: @output, sandbox: true)
      converter.call(sources: sources).each do |org, markdown|
        original = File.join(stage, org)
        destination = File.join(stage, markdown || org.sub(/\.org\z/, ".md"))
        raise Error, "Markdown fileがありません: #{destination}" unless File.file?(destination)

        if markdown
          timestamp = File.mtime(original)
          File.utime(timestamp, timestamp, destination)
        end
        File.delete(original)
      end
    end

    def web_release(public_dir, target)
      validate_release_target!(public_dir)
      Dir.mktmpdir("mkstack-web-") do |stage|
        stage_directory(public_dir, stage)
        Dir.mktmpdir("mkstack-org-") do |originals|
          stage_project(originals, public_dir)
          org_files(originals).each do |org|
            next unless File.file?(File.join(stage, org.sub(/\.org\z/, ".md")))

            FileUtils.cp(File.join(originals, org), File.join(stage, org), preserve: true)
          end
        end
        release(stage, target, remote: true)
      end
    end

    def org_files(root)
      Dir.glob("**/*.org", File::FNM_DOTMATCH, base: root).select do |path|
        File.file?(File.join(root, path))
      end
    end

    def validate_release_target!(target)
      root = File.realpath(@root)
      resolved = resolve_path(target)
      if File.symlink?(target) || resolved == root ||
         root.start_with?(trailing_slash(resolved)) || resolved.start_with?(trailing_slash(root))
        raise Error, "公開用directoryはprojectから独立したdirectoryを指定してください: #{target}"
      end
    end

    def resolve_path(path)
      # まだ存在しないdirectoryも，既存の親directoryから実際の場所を解決する．
      pathname = Pathname.new(path)
      parent = pathname.ascend.find(&:exist?)
      File.expand_path(pathname.relative_path_from(parent), parent.realpath)
    end

    def stage_project(stage, target)
      shared_paths = shared_directories(@config[:shared_dirs])
      return stage_directory(@root, stage) if shared_paths.empty?

      shared_paths.each do |path|
        source = File.join(@root, path)
        unless File.symlink?(source) && File.directory?(source)
          raise Error, "shared directoryはdirectory symlinkである必要があります: #{source}"
        end
      end

      stage_directory(@root, stage, extra_options: ["--links"])
      links = Find.find(stage).select { |path| File.symlink?(path) }
      links.each { |path| File.unlink(path) }

      public_target = resolve_path(target)
      shared_paths.select { |path| links.include?(File.join(stage, path)) }.each do |path|
        source = File.join(@root, path)
        real_source = File.realpath(source)
        if real_source.split("/").any? { |part| part == ".git" || part.start_with?("hidden_") }
          raise Error, "非公開pathをshared directoryには指定できません: #{path}"
        end
        if real_source == public_target || real_source.start_with?(trailing_slash(public_target)) ||
           public_target.start_with?(trailing_slash(real_source))
          raise Error, "公開用directoryをshared directoryには指定できません: #{path}"
        end

        stage_directory(source, File.join(stage, path))
      end
    end

    def stage_directory(source, stage, extra_options: [])
      FileUtils.mkdir_p(stage)
      options = STAGE_OPTIONS + PUBLIC_EXCLUDES.map { |pattern| "--exclude=#{pattern}" }
      options += extra_options
      if File.file?(File.join(source, ".rsync_filter_md"))
        options << "--filter=merge .rsync_filter_md"
      end
      options << "--filter=dir-merge .rsync_filter"
      transfer(source, stage, options)
    end

    def release(stage, target, remote: false)
      FileUtils.mkdir_p(target) unless remote || @dry_run
      options = STAGE_OPTIONS + RELEASE_OPTIONS
      options << "--dry-run" if @dry_run
      options.concat(%w[-z --rsh=ssh]) if remote
      transfer(stage, target, options)
    end

    def lecture
      @config.fetch(:lecture, "intro_info")
    end

    def shared_directories(paths)
      Array(paths).map do |path|
        relative = path.to_s.sub(%r{/+\z}, "")
        invalid = relative.empty? || relative.start_with?("/") || relative.split("/").include?("..")
        raise Error, "不正なshared directory pathです: #{relative}" if invalid

        relative
      end.uniq
    end

    def directory(source, target, remote: false, extra_options: [])
      source = File.expand_path(source, @root)
      raise Error, "source directoryがありません: #{source}" unless File.directory?(source)

      target = File.expand_path(target, @root) unless remote
      FileUtils.mkdir_p(target) unless remote || @dry_run

      options = OPTIONS.dup
      options << "--dry-run" if @dry_run
      options.concat(extra_options)
      options << "--filter=dir-merge .rsync_filter"
      options.concat(EXCLUDES.map { |pattern| "--exclude=#{pattern}" })
      options.concat(%w[-z --rsh=ssh]) if remote

      transfer(source, target, options)
    end

    def transfer(source, target, options)
      command = ["rsync", *options, "./", trailing_slash(target)]
      @output.puts command.join(" ")
      return if system(*command, chdir: source)

      raise Error, "rsyncに失敗しました．"
    end

    def trailing_slash(path)
      "#{path.to_s.sub(%r{/+\z}, "")}/"
    end
  end
end
