# frozen_string_literal: true

require "pathname"

module Mkstack
  class OrgToMarkdownConverter
    METADATA_FILTER = File.expand_path("pandoc/org_to_markdown_metadata.lua", __dir__).freeze

    def initialize(root:, max_level: 2, force: false, pandoc: ENV.fetch("PANDOC", "pandoc"),
                   output: $stdout, command_runner: nil, sandbox: false)
      @root = Pathname.new(root).expand_path
      @max_level = Integer(max_level)
      @force = force
      @pandoc = pandoc
      @output = output
      @command_runner = command_runner || method(:system_command)
      @sandbox_options = sandbox ? %w[--sandbox --fail-if-warnings] : []

      raise Error, "LEVELは1以上で指定してください．" if @max_level < 1
    end

    def call(sources: org_files)
      raise Error, "対象となるOrg fileが見つかりませんでした．" if sources.empty?

      sources.to_h do |source|
        destination = Pathname.new(source).sub_ext(".md").to_s
        if absolute(destination).exist? && !@force
          @output.puts "既存fileをスキップしました: #{destination}"
          next [source, nil]
        end

        run!(
          @pandoc,
          *@sandbox_options,
          "--from=org",
          "--to=gfm",
          "--standalone",
          "--lua-filter", METADATA_FILTER,
          "--wrap=none",
          "--output", destination,
          "--",
          source
        )
        raise Error, "Markdownが生成されませんでした: #{destination}" unless absolute(destination).file?

        @output.puts "#{source} -> #{destination}"
        [source, destination]
      end
    end

    private

    def org_files
      Dir.glob(@root.join("**/*.org").to_s).filter_map do |path|
        next unless File.file?(path)

        relative = Pathname.new(path).relative_path_from(@root)
        relative.to_s if relative.each_filename.count <= @max_level
      end.sort
    end

    def run!(*command)
      @output.puts command.join(" ")
      return if @command_runner.call(command, @root.to_s)

      raise Error, "commandの実行に失敗しました: #{command.join(" ")}"
    end

    def system_command(command, directory)
      system(*command, chdir: directory)
    end

    def absolute(path)
      @root.join(path).cleanpath
    end
  end
end
