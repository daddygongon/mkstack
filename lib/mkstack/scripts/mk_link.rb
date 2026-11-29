# frozen_string_literal: true

require "open3"
require "optparse"
require "yaml"

options = { config: ".hc_config.yaml", verbose: false }
OptionParser.new do |parser|
  parser.on("--config PATH", String, "設定ファイル") { |path| options[:config] = path }
  parser.on("--verbose", "HTML変換commandの詳細を表示") { options[:verbose] = true }
end.parse!

semi_lattice_file = ".semi_lattice/semi_lattice.yaml"
data = YAML.load_file(semi_lattice_file)
config = YAML.load_file(options[:config])
source_format = config.fetch(:source_format, "org").to_s
unless %w[org markdown].include?(source_format)
  warn "source_formatはorgまたはmarkdownで指定してください: #{source_format}"
  exit 1
end

source_extension = source_format == "markdown" ? ".md" : ".org"

# upにはcanvas.htmlを使う．
canvas_file = "canvas.html"
up = File.exist?(canvas_file) ? canvas_file : config[:source_html]
puts "source format: #{source_format}"
puts "link順: #{semi_lattice_file}"
puts "up link: #{up}"

# nodesの掲載順に，HTMLと対応するsource fileを抽出する．
hrefs = data.fetch(:nodes).filter_map.with_index do |node, node_i|
  href = node[:file_path]
  unless href.is_a?(String)
    warn "file_path異常: node=#{node_i}, name=#{node[:name].inspect}"
    next
  end

  next unless href.end_with?(".html")
  next unless File.exist?(href.sub(/\.html\z/, source_extension))

  href
end


def formatted_links(source_format, up_move, hrefs, index, up)
  targets = {
    "prev_button" => "#{up_move}#{hrefs[(index - 1) % hrefs.size]}",
    "up_button" => "#{up_move}#{up}",
    "next_button" => "#{up_move}#{hrefs[(index + 1) % hrefs.size]}"
  }

  targets.to_h do |button, target|
    link = if source_format == "markdown"
             "[#{button}](#{target})"
           else
             "[[file:#{target}][#{button}]]"
           end
    [button, link]
  end
end

def update_links(source_file, source_format, links)
  lines = File.readlines(source_file)
  updated = Hash.new(0)

  lines.each_with_index do |_line, line_index|
    links.each do |button, link|
      if source_format == "markdown"
        pattern = /\[#{Regexp.escape(button)}\]\([^)]+\)/
        next unless lines[line_index].match?(pattern)

        lines[line_index] = lines[line_index].sub(pattern, link)
      else
        next unless lines[line_index].include?("[#{button}]]")

        lines[line_index] = "#{link}\n"
      end
      updated[button] += 1
    end
  end

  File.write(source_file, lines.join)
  updated
end

source_files = []
puts "更新対象: #{hrefs.size} files"

hrefs.each_with_index do |href, index|
  source_file = href.sub(/\.html\z/, source_extension)
  source_files << source_file

  up_move = "../" * href.count("/")
  links = formatted_links(source_format, up_move, hrefs, index, up)
  updated = update_links(source_file, source_format, links)

  puts "対象: #{source_file}"
  links.each do |button, link|
    if updated[button].positive?
      puts "  更新: #{link}"
    else
      puts "  未更新（#{button} markerなし）: #{link}"
    end
  end
end

puts "HTML変換: #{source_files.size} files"

if source_format == "markdown"
  filter = File.expand_path("../pandoc/markdown_links.lua", __dir__)
  source_files.each do |source_file|
    html_file = source_file.sub(/\.md\z/, ".html")
    command = [
      "pandoc",
      "--from=gfm",
      "--to=html5",
      "--standalone",
      "--lua-filter", filter,
      "--output", html_file,
      source_file
    ]
    puts command.join(" ") if options[:verbose]
    begin
      stdout, stderr, status = Open3.capture3(*command)
    rescue Errno::ENOENT
      warn "MarkdownからHTMLへの変換に失敗しました．"
      warn "原因: Pandoc commandが見つかりません．PandocのinstallとPATHを確認してください．"
      exit 1
    end
    next if status.success?

    warn "MarkdownからHTMLへの変換に失敗しました．"
    warn "対象: #{source_file}"
    warn "原因: Pandocがエラー終了しました．"
    if options[:verbose]
      warn "\n--- Pandoc stdout ---"
      warn stdout unless stdout.empty?
      warn "\n--- Pandoc stderr ---"
      warn stderr unless stderr.empty?
    else
      warn "詳細を表示するには `mkstack mk_link --verbose` を実行してください．"
    end
    exit 1
  end

  puts "Markdownリンクを更新し，HTMLへ変換しました（#{source_files.size} files）．"
  exit
end

emacs_args = [
  "--batch", "-l", File.expand_path("~/.emacs.d/init.el"),
  "--eval", "(setq inhibit-message t message-log-max nil)"
]
source_files.each do |source_file|
  marker = "MKSTACK_EXPORTING\t#{source_file}\n".dump
  emacs_args.concat ["--eval", "(princ #{marker})", source_file, "-f", "org-html-export-to-html"]
end
emacs_args << "--kill"

begin
  stdout, stderr, status = Open3.capture3("emacs", *emacs_args)
rescue Errno::ENOENT
  warn "OrgからHTMLへの変換に失敗しました．"
  warn "原因: Emacs commandが見つかりません．EmacsのinstallとPATHを確認してください．"
  exit 1
end
if status.success?
  puts "Orgリンクを更新し，HTMLへ変換しました（#{source_files.size} files）．"
  exit
end

failed_file = stdout.scan(/^MKSTACK_EXPORTING\t(.+)$/).last&.first
broken_link = stderr.match(/Unable to resolve link:\s+\\?"([^"\\]+)\\?"/)&.captures&.first
emacs_error = stderr.lines.find { |line| line.match?(/^Error:/) }&.strip

warn "OrgからHTMLへの変換に失敗しました．"
warn "対象: #{failed_file}" if failed_file
if broken_link
  warn "原因: Orgリンクを解決できません: #{broken_link}"
elsif emacs_error
  warn "原因: #{emacs_error}"
else
  warn "原因: Emacsがエラー終了しました．"
end

if options[:verbose]
  warn "\n--- Emacs stdout ---"
  warn stdout unless stdout.empty?
  warn "\n--- Emacs stderr ---"
  warn stderr unless stderr.empty?
else
  warn "詳細を表示するには `mkstack mk_link --verbose` を実行してください．"
end
exit 1
