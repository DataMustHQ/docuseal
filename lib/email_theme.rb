# frozen_string_literal: true

# Styles the body of an email with inline CSS, because mail programs ignore stylesheets. The templates and
# the texts that users write in the settings stay plain HTML:
# a paragraph that is only a link with a label becomes a button, and one that is only a code becomes large.
module EmailTheme
  SANS = "font-family:Figtree,'Segoe UI',Arial,Helvetica,sans-serif;"
  SERIF = "font-family:Newsreader,Georgia,'Times New Roman',serif;"
  TEXT = "margin:0 0 16px;#{SANS}font-size:16px;line-height:24px;color:#3a4252;".freeze
  LINK = 'color:#1f5faf;word-break:break-word;'
  BUTTON = 'display:inline-block;padding:12px 22px;background-color:#1f5faf;border:2px solid #1f5faf;' \
           "color:#ffffff;#{SANS}font-size:16px;font-weight:bold;line-height:20px;text-decoration:none;".freeze
  CODE = "margin:0 0 16px;#{SANS}font-size:28px;line-height:36px;letter-spacing:4px;color:#111827;".freeze

  module_function

  def call(html)
    doc = Nokogiri::HTML.fragment(html.to_s)

    doc.css('p, li').each { |node| node['style'] = TEXT }

    doc.css('a').each { |node| node['style'] = button?(node) ? BUTTON : LINK }

    doc.css('p > b, p > strong').each do |node|
      node.parent['style'] = CODE if only_child?(node) && node.text.strip.match?(/\A\d{4,8}\z/)
    end

    doc.to_html
  end

  def button?(link)
    label = link.text.strip

    label.present? && link.parent.name == 'p' && only_child?(link) && !label.match?(%r{\Ahttps?://}i)
  end

  def only_child?(node)
    node.parent.text.strip == node.text.strip
  end
end
