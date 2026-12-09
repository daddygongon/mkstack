# frozen_string_literal: true

require "find"
require "yaml"

module Mkstack
  class StyleSync
    CSS_NAMES = %w[.style.css .style_w_link_button.css .theme.css].freeze
    CONTENT_PATTERNS = %w[*readme*.org *readme*.md *canvas*.html].freeze

    def self.default_config_path
      File.join(Dir.home, ".config", "mkstack", "sync_styles.yaml")
    end

    def initialize(config_path:, source_dir:, dry_run:)
      @config_path = config_path
      @config_dir = File.dirname(config_path)
      @default_source_dir = source_dir
      @dry_run = dry_run
    end

    def call
      config = YAML.safe_load_file(@config_path)
      targets = config["targets"] if config.is_a?(Hash)
      unless targets.is_a?(Array) && !targets.empty?
        raise Error, "targetsに同期先を指定してください: #{@config_path}"
      end

      source_dir = config["source_dir"] ? expand(config["source_dir"], @config_dir) : @default_source_dir
      sources = CSS_NAMES.to_h { |name| [name, File.binread(File.join(source_dir, name))] }
      plan = targets.flat_map { |target| plan_target(target, sources) }
      plan.each do |path, contents|
        if File.file?(path) && File.binread(path) == contents
          puts "same         #{path}"
        else
          puts "#{@dry_run ? 'would update' : 'update      '} #{path}"
          File.binwrite(path, contents) unless @dry_run
        end
      end
    rescue Errno::ENOENT => e
      raise Error, "ファイルが見つかりません: #{e.message}"
    rescue Psych::Exception, SystemCallError => e
      raise Error, e.message
    end

    private

    def expand(path, base)
      unless path.is_a?(String) && !path.strip.empty?
        raise Error, "空でないパスを指定してください: #{@config_path}"
      end

      File.expand_path(path, base)
    end

    def plan_target(target, sources)
      raise Error, "targetsの各項目にはpathを指定してください: #{@config_path}" unless target.is_a?(Hash)

      layout = target.fetch("layout", "hidden")
      files = case layout
              when "hidden" then sources
              when "docs" then docs_files(sources)
              else raise Error, "不明なレイアウトです: #{layout}"
              end

      target_directories(target["path"]).flat_map do |directory|
        entries = files.map { |name, contents| [File.join(directory, name), contents] }
        entries.concat(wrapper_entries(directory, target["wrapper_dirs"], sources)) if layout == "docs"
        entries
      end
    end

    def target_directories(path)
      expanded = expand(path, @config_dir)
      if path.end_with?("/**")
        root = expand(path.delete_suffix("**"), @config_dir)
        require_directory!(root)
        return recursive_directories(root)
      end

      if path.match?(/[?*\[]/)
        matches = Dir.glob(expanded).select { |dir| File.directory?(dir) && !File.symlink?(dir) }
        raise Error, "同期先に一致するディレクトリがありません: #{path}" if matches.empty?

        return matches
      end

      require_directory!(expanded)
      [expanded]
    end

    def recursive_directories(root)
      Find.find(root).filter_map do |path|
        next unless File.directory?(path)

        Find.prune if path != root && (File.symlink?(path) || File.basename(path).start_with?("."))
        path if CONTENT_PATTERNS.any? do |pattern|
          Dir.glob(pattern, base: path).any? { |name| File.file?(File.join(path, name)) }
        end
      end
    end

    def require_directory!(path)
      raise Error, "ディレクトリが見つかりません: #{path}" unless File.directory?(path)
    end

    def docs_files(sources)
      {
        "style.css" => rewrite_import(sources.fetch(".style.css"), ".theme.css", "./theme.css"),
        "style_w_link_button.css" => rewrite_import(
          sources.fetch(".style_w_link_button.css"), "./.style.css", "./style.css"
        ),
        "theme.css" => sources.fetch(".theme.css")
      }
    end

    def wrapper_entries(directory, wrappers, sources)
      Array(wrappers).map do |relative_path|
        path = expand(relative_path, directory)
        require_directory!(path)
        contents = rewrite_import(sources.fetch(".style_w_link_button.css"), "./.style.css", "../style.css")
        [File.join(path, "style_w_link_button.css"), contents]
      end
    end

    def rewrite_import(contents, before, after)
      original = %(@import url("#{before}");)
      raise Error, "CSSテンプレートに #{original} がありません" unless contents.include?(original)

      contents.sub(original, %(@import url("#{after}");))
    end
  end
end
