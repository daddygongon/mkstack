# frozen_string_literal: true

module Mkstack
  module DarkModeImages
    IMG_TAG_PATTERN = /<img(?=\s|\/?>)(?:"[^"]*"|'[^']*'|[^'"<>])*>/i
    PICTURE_PATTERN = /<picture\b[^>]*>.*?<\/picture\s*>/im
    ATTRIBUTE_PATTERN = %r{([^\s/=<>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?}
    SLIDE_PATTERN = /\A(.+)\.([0-9]+)\.png\z/

    def self.update(html_path)
      unless %w[.html .htm].include?(File.extname(html_path).downcase) && File.file?(html_path)
        raise Error, "HTMLファイルを指定してください: #{html_path}"
      end

      original = File.binread(html_path)
      converted = transform(original, File.dirname(html_path))
      return false if converted == original

      File.binwrite(html_path, converted)
      true
    rescue SystemCallError => e
      raise Error, e.message
    end

    def self.transform(html, html_dir)
      html.gsub(/<!--.*?(?:-->|\z)|#{PICTURE_PATTERN}|(#{IMG_TAG_PATTERN})/m) do |tag|
        img = Regexp.last_match(1)
        next tag unless img

        attrs = img[4...-1].scan(ATTRIBUTE_PATTERN)
        src = attrs.find { |name, *| name.casecmp?("src") }
        src_value = src && (src[1] || src[2] || src[3])
        next img unless src_value

        dark_path = dark_path_for(src_value)
        next img unless dark_path && File.file?(File.join(html_dir, dark_path))

        source = %(<source media="(prefers-color-scheme: dark)" srcset="#{dark_path}" />)
        "<picture>#{source}#{img}</picture>"
      end
    end

    def self.dark_path_for(src)
      parts = src.split("/", -1)
      return unless parts.length == 3 && parts.first == "."

      _, folder, filename = parts
      slide = SLIDE_PATTERN.match(filename)
      return unless slide && slide[1] == folder

      dark_folder = "#{folder}_dark"
      "./#{dark_folder}/#{dark_folder}.#{slide[2]}.png"
    end

    private_class_method :transform, :dark_path_for
  end
end
