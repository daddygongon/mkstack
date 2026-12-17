# frozen_string_literal: true

require "cgi"
require "fileutils"
require "pathname"
require "rbconfig"
require "yaml"

require_relative "markdown_exporter"

module Mkstack
  class CanvasBuilder
    INPUT_YAML = Pathname.new(".semi_lattice/dir_node_edge.yaml").freeze
    LAYOUT_YAML = Pathname.new(".semi_lattice/semi_lattice.yaml").freeze
    IMAGE_EXTENSIONS = %w[avif bmp gif heic heif ico jpe jpeg jpg jxl png svg tif tiff webp].freeze
    STACK_ICON = ".semi_lattice/icons/stack.png"
    FOLDER_ICON = ".semi_lattice/icons/folder.png"
    SOURCE_FORMATS = %w[org markdown].freeze

    def initialize(root:, max_level: 2, open: false, emacs: ENV.fetch("EMACS", "emacs"),
                   pandoc: ENV.fetch("PANDOC", "pandoc"), source_format: "org", source_glob: nil,
                   output: $stdout, error: $stderr, command_runner: nil)
      @root = Pathname.new(root).expand_path
      @max_level = Integer(max_level)
      @open = open
      @emacs = emacs
      @pandoc = pandoc
      @source_format = source_format.to_s
      @source_glob = source_glob
      @output = output
      @error = error
      @command_runner = command_runner || method(:system_command)

      raise Error, "LEVELは1以上で指定してください．" if @max_level < 1
      unless SOURCE_FORMATS.include?(@source_format)
        raise Error, "source_formatはorgまたはmarkdownで指定してください: #{@source_format}"
      end
    end

    def call
      result = build
      view if @open
      result
    end

    def build
      @output.puts "[1/4] #{source_label} buttonsを更新し，HTMLを生成します．"
      export

      @output.puts "[2/4] Canvas配置用graphを生成します．"
      graph

      @output.puts "[3/4] hc viewでnodeを配置します．"
      layout

      @output.puts "[4/4] canvas.htmlを生成します．"
      render
    end

    def export
      sources = source_files
      raise Error, "対象となる#{source_label} fileが見つかりませんでした．" if sources.empty?

      html_by_source = sources.to_h { |source| [source, source_export_path(source)] }
      rewrite_buttons(sources, html_by_source)

      return export_markdown if @source_format == "markdown"

      init_file = File.expand_path("~/.emacs.d/init.el")
      arguments = [
        "--batch", "-l", init_file,
        "--eval", "(setq inhibit-message t message-log-max nil backtrace-on-error-noninteractive nil)",
        "--eval", <<~ELISP
          (progn
            (defvar mkstack-export-root default-directory)
            (defun mkstack-export-org ()
              (let ((source (file-relative-name buffer-file-name mkstack-export-root)))
                (condition-case err
                    (org-html-export-to-html)
                  (error (error "%s: %s" source (error-message-string err)))))))
        ELISP
      ]
      sources.each { |source| arguments.concat [source, "-f", "mkstack-export-org"] }
      arguments << "--kill"
      result = @command_runner.call([@emacs, *arguments], @root.to_s)
      if result.nil?
        raise Error, "Emacsを起動できませんでした: #{@emacs}"
      elsif !result
        raise Error, "OrgからHTMLへの変換を中止しました．"
      end

      html_by_source.each do |source, html|
        raise Error, "HTMLが生成されませんでした: #{html}" unless absolute(html).file?

        @output.puts "#{source} -> #{html}"
      end
      html_by_source
    end

    def graph
      html_by_source = source_files.to_h { |source| [source, source_export_path(source)] }
      source_by_html = html_by_source.invert
      files = html_files
      if files.empty?
        raise Error, "Canvas対象のHTMLがありません．先に `mkstack mk_canvas export` を実行してください．"
      end

      FileUtils.mkdir_p(absolute(INPUT_YAML.dirname))
      File.write(absolute(INPUT_YAML), YAML.dump(build_graph(files, source_by_html)))

      @output.puts "#{INPUT_YAML} を生成しました（#{source_label}／HTML #{files.length}件）．"
      files.each { |file| @output.puts "  - #{file}" }
      INPUT_YAML
    end

    def layout
      unless absolute(INPUT_YAML).file?
        raise Error, "#{INPUT_YAML} がありません．先に `mkstack mk_canvas graph` を実行してください．"
      end

      run!("hc", "view", "-n", INPUT_YAML.to_s)
      raise Error, "#{LAYOUT_YAML} が生成されませんでした．" unless absolute(LAYOUT_YAML).file?

      LAYOUT_YAML
    end

    def render
      unless absolute(LAYOUT_YAML).file?
        raise Error, "#{LAYOUT_YAML} がありません．先に `mkstack mk_canvas layout` を実行してください．"
      end

      generator = Mkstack.script_path("mk_canvas.rb")
      raise Error, "生成scriptが見つかりません: #{generator}" unless File.file?(generator)

      run!(RbConfig.ruby, generator)
      canvas = absolute("canvas.html")
      raise Error, "canvas.htmlが生成されませんでした．" unless canvas.file?

      canvas
    end

    def view
      unless absolute("canvas.html").file?
        raise Error, "canvas.htmlがありません．先に `mkstack mk_canvas render` を実行してください．"
      end

      run!("hc", "view")
    end

    private

    def files_at_level(extension)
      pattern = @root.join("**/*.#{extension}").to_s
      Dir.glob(pattern).filter_map do |path|
        next unless File.file?(path)

        relative = Pathname.new(path).relative_path_from(@root)
        relative.to_s if relative.each_filename.count <= @max_level
      end.sort
    end

    def org_files
      files_at_level("org")
    end

    def markdown_files
      files_at_level("md")
    end

    def source_files
      return files_matching_source_glob if @source_glob

      @source_format == "markdown" ? markdown_files : org_files
    end

    def files_matching_source_glob
      pattern = Pathname.new(@source_glob)
      if pattern.absolute? || pattern.each_filename.first == ".."
        raise Error, "GLOBは対象directoryからの相対pathで指定してください: #{@source_glob}"
      end

      Dir.glob(@source_glob, base: @root.to_s).filter_map do |path|
        relative = Pathname.new(path).cleanpath
        next if relative.each_filename.first == ".."
        next unless absolute(relative).file?

        relative.to_s
      end.sort
    end

    def html_files
      files_at_level("html").reject { |file| file == "canvas.html" }
    end

    def org_text(file)
      source_text(file)
    end

    def source_text(file)
      File.read(absolute(file), encoding: "UTF-8", invalid: :replace, undef: :replace)
    end

    def org_export_path(file, text = org_text(file))
      export_name = text[/^#\+EXPORT_FILE_NAME:\s*(.+?)\s*$/i, 1]
      name = export_name ? export_name.strip : Pathname.new(file).basename(".org").to_s
      name += ".html" if File.extname(name).empty?

      path = Pathname.new(file).dirname.join(name).cleanpath
      if path.absolute? || path.each_filename.first == ".."
        raise Error, "project外へのHTML出力は指定できません: #{path}"
      end

      path.to_s
    end

    def source_export_path(file)
      return org_export_path(file) if @source_format == "org"

      Pathname.new(file).sub_ext(".html").to_s
    end

    def org_title(text)
      text[/^#\+TITLE:\s*(.+?)\s*$/i, 1]&.strip
    end

    def markdown_title(text)
      text[/^title:\s*(.+?)\s*$/i, 1]&.strip&.sub(/\A(["'])(.*)\1\z/, "\\2")
    end

    def org_icon_path(file, text = org_text(file))
      image_pattern = IMAGE_EXTENSIONS.join("|")
      image_regexp = /\[\[file:([^\]\n]+\.(?:#{image_pattern}))(?:\]\[[^\]]*\])?\]\]/i
      in_block = false

      text.each_line do |line|
        in_block = true if line.match?(/^\s*#\+begin_/i)
        next if in_block || line.match?(/^\s*#(?!\+)/)

        source = line[image_regexp, 1]
        next unless source
        next if source.match?(%r{\A(?:[a-z][a-z0-9+.-]*:|//|/)}i)

        return Pathname.new(file).dirname.join(source.sub(%r{\A\./}, "")).cleanpath.to_s
      ensure
        in_block = false if line.match?(/^\s*#\+end_/i)
      end

      nil
    end

    def markdown_icon_path(file, text = source_text(file))
      image_pattern = IMAGE_EXTENSIONS.join("|")
      image_regexp = /!\[[^\]]*\]\(<?([^\s)>]+\.(?:#{image_pattern}))>?(?:\s+["'][^)]*["'])?\)/i
      fence = nil

      text.each_line do |line|
        if (marker = line[/^\s*(`{3,}|~{3,})/, 1])
          fence = fence ? nil : marker[0]
          next
        end
        next if fence

        source = line[image_regexp, 1]
        next unless source
        next if source.match?(%r{\A(?:[a-z][a-z0-9+.-]*:|//|/)}i)

        return Pathname.new(file).dirname.join(source.sub(%r{\A\./}, "")).cleanpath.to_s
      end

      nil
    end

    def source_label
      @source_format == "markdown" ? "Markdown" : "Org"
    end

    def source_title(text)
      @source_format == "markdown" ? markdown_title(text) : org_title(text)
    end

    def source_icon_path(file)
      @source_format == "markdown" ? markdown_icon_path(file) : org_icon_path(file)
    end

    def html_title(html)
      title = html[/<title\b[^>]*>(.*?)<\/title>/mi, 1]
      return unless title

      CGI.unescapeHTML(title.gsub(/<[^>]+>/, "").gsub(/\s+/, " ").strip)
    end

    def node_name(html_file, source_file = nil)
      html_path = absolute(html_file)
      if html_path.file?
        title = html_title(File.read(html_path, encoding: "UTF-8", invalid: :replace, undef: :replace))
        return title if title && !title.empty?
      end

      title = source_title(source_text(source_file)) if source_file
      title || Pathname.new(html_file).basename(".html").to_s.tr("_-", " ")
    end

    def html_node(id, html_file, source_file = nil, fallback_icon: FOLDER_ICON)
      {
        id: id,
        name: node_name(html_file, source_file),
        type: "icon",
        file_path: html_file,
        icon_path: (source_file && source_icon_path(source_file)) || fallback_icon
      }
    end

    def directories_for(files)
      directories = ["."]
      files.each do |file|
        directory = Pathname.new(file).dirname
        until directory.to_s == "."
          directories << directory.to_s
          directory = directory.dirname
        end
      end

      directories.uniq.sort_by do |directory|
        [directory == "." ? 0 : Pathname.new(directory).each_filename.count, directory]
      end
    end

    def relative_link(from_source, target_html)
      relative = Pathname.new(target_html).relative_path_from(Pathname.new(from_source).dirname).to_s
      relative.include?(File::SEPARATOR) ? relative : "./#{relative}"
    end

    def rewrite_buttons(sources, html_by_source)
      pages = sources.map { |source| html_by_source.fetch(source) }

      sources.each_with_index do |source, index|
        targets = {
          "prev_button" => pages[(index - 1) % pages.length],
          "up_button" => "canvas.html",
          "next_button" => pages[(index + 1) % pages.length]
        }
        path = absolute(source)
        original = File.read(path, encoding: "UTF-8")
        lines = original.lines
        replaced = {}

        lines.each_with_index do |line, line_index|
          break if @source_format == "org" && line.match?(/^\*+\s/)

          targets.each do |button, target|
            next if replaced[button]

            if @source_format == "markdown"
              pattern = /\[#{Regexp.escape(button)}\]\([^)]+\)/
              next unless line.match?(pattern)

              lines[line_index] = line.sub(pattern, "[#{button}](#{relative_link(source, target)})")
            else
              next unless line.include?("[#{button}]]")

              lines[line_index] = "[[file:#{relative_link(source, target)}][#{button}]]\n"
            end
            replaced[button] = true
          end
        end

        missing = targets.keys - replaced.keys
        @error.puts "buttonsが見つかりません: #{source} (#{missing.join(", ")})" unless missing.empty?
        updated = lines.join
        File.write(path, updated) if updated != original
      end
    end

    def export_markdown
      MarkdownExporter.new(
        root: @root,
        max_level: @max_level,
        pandoc: @pandoc,
        output: @output,
        command_runner: @command_runner
      ).call(sources: source_files)
    end

    def build_graph(files, source_by_html)
      nodes = []
      edges = []
      directory_ids = {}
      representative_files = []
      next_id = 1

      directories_for(files).each do |directory|
        readme_source = directory == "." ? "readme.#{source_extension}" :
          File.join(directory, "readme.#{source_extension}")
        representative_html = source_by_html.key(readme_source)
        representative_html = nil unless files.include?(representative_html)
        directory_ids[directory] = next_id

        if representative_html
          fallback_icon = directory == "." ? STACK_ICON : FOLDER_ICON
          nodes << html_node(next_id, representative_html, readme_source, fallback_icon: fallback_icon)
          representative_files << representative_html
        else
          nodes << {
            id: next_id,
            name: directory == "." ? "Bundler and TDD" : Pathname.new(directory).basename.to_s.tr("_-", " "),
            type: directory == "." ? "stack" : "dir",
            file_path: directory
          }
        end

        unless directory == "."
          parent = Pathname.new(directory).dirname.to_s
          edges << { from: directory_ids.fetch(parent), to: next_id }
        end
        next_id += 1
      end

      (files - representative_files).each do |file|
        parent = Pathname.new(file).dirname.to_s
        nodes << html_node(next_id, file, source_by_html[file])
        edges << { from: directory_ids.fetch(parent), to: next_id }
        next_id += 1
      end

      { nodes: nodes, edges: edges }
    end

    def source_extension
      @source_format == "markdown" ? "md" : "org"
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
