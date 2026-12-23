# frozen_string_literal: true

RSpec.describe EmailTheme do
  it 'makes a button of a link that is alone in its paragraph' do
    html = described_class.call('<p><a href="https://example.com/s/abc?t=1&amp;u=2">Review and Sign</a></p>')

    expect(html).to include('href="https://example.com/s/abc?t=1&amp;u=2"', 'background-color:#1f5faf')
  end

  it 'keeps a bare address and a link inside a sentence as links' do
    html = described_class.call('<p><a href="https://example.com">https://example.com</a></p>' \
                                '<p>Read <a href="https://example.com">this</a> first.</p>')

    expect(html).not_to include('background-color')
  end

  it 'makes a code large' do
    expect(described_class.call('<p><b>123456</b></p>')).to include('letter-spacing:4px', '<b>123456</b>')
  end

  it 'keeps escaped text escaped, and other languages' do
    html = described_class.call('<p>&lt;script&gt; Grüße 日本語</p>')

    expect(html).to include('&lt;script&gt; Grüße 日本語')
  end
end
