# frozen_string_literal: true

module Api
  # POST /api/templates/from_pdf: a template from a PDF sent as base64, with the signer fields placed by
  # the caller. The open-source server had no API route that takes a new document; this one reuses
  # the same attachment code as the web upload (Templates::CreateAttachments).
  #
  #   { "name": "NDA", "folder_name": "Contracts", "external_id": "nda-42",
  #     "documents": [{ "name": "NDA", "file": "<base64 PDF>",
  #                     "fields": [{ "name": "Client signature", "type": "signature", "role": "Client",
  #                                  "required": true,
  #                                  "areas": [{ "x": 0.1, "y": 0.8, "w": 0.35, "h": 0.06, "page": 1 }] }] }] }
  #
  # The request shape is close to DocuSeal's cloud API (POST /templates/pdf), but this route has its
  # own path because its units differ: the cloud route takes pixel coordinates, while here x, y, w and
  # h are fractions (0 to 1) of the page width and height, measured from the top-left corner, and page
  # starts at 1. A client that sends fractions to a server without this route gets a 404, never a
  # template with every field in the wrong place. Signer roles are the fields' `role` values in order
  # of first use (a field without a role goes to the first one; no fields at all gives one
  # "First Party"). The PDF's own form fields are not imported, and shared_link is not accepted: a
  # template made here is never public. Every input is checked before anything is stored, and the
  # template is removed again if storing its documents fails.
  class TemplatesPdfController < ApiBaseController
    FIELD_TYPES = %w[text signature initials date datenow number checkbox].freeze
    MAX_FILE_SIZE = 20.megabytes
    MAX_DOCUMENTS = 10
    MAX_FIELDS = 300
    DATA_URI_PREFIX = %r{\Adata:application/pdf;base64,}i

    InvalidParams = Class.new(StandardError)

    def create
      template = Template.new(account: current_account, author: current_user, source: :api)

      authorize!(:create, template)

      documents = parse_documents

      assign_attributes(template, documents)
      create_with_documents!(template, documents)

      WebhookUrls.enqueue_events(template, 'template.created')

      SearchEntries.enqueue_reindex(template)

      render json: Templates::SerializeForApi.call(template)
    rescue InvalidParams => e
      render json: { error: e.message }, status: :unprocessable_content
    end

    private

    def assign_attributes(template, documents)
      roles = documents.flat_map { |doc| doc[:fields].pluck(:role) }.compact.uniq.presence ||
              [I18n.t(:first_party)]

      template.name = params[:name].to_s.strip.presence || documents.first[:name]
      template.external_id = params[:external_id].to_s.strip.presence
      template.folder = TemplateFolders.find_or_create_by_name(current_user, params[:folder_name])
      template.submitters = roles.map { |name| { 'name' => name, 'uuid' => SecureRandom.uuid } }

      Templates.maybe_assign_access(template)

      template
    end

    def create_with_documents!(template, documents)
      template.save!

      role_uuids = template.submitters.to_h { |s| [s['name'], s['uuid']] }
      schema = []
      fields = []

      documents.each do |doc|
        attachment = Templates::CreateAttachments.handle_pdf_or_image(template, build_file(doc), doc[:data])

        schema << { 'attachment_uuid' => attachment.uuid, 'name' => doc[:name] }
        fields.concat(doc[:fields].map { |field| build_field(field, attachment, role_uuids, template) })
      end

      template.update!(schema:, fields:)
    rescue StandardError
      template.destroy if template.persisted?

      raise
    end

    def build_field(field, attachment, role_uuids, template)
      {
        'uuid' => SecureRandom.uuid,
        'submitter_uuid' => role_uuids.fetch(field[:role], template.submitters.first['uuid']),
        'name' => field[:name],
        'type' => field[:type],
        'required' => field[:required],
        'preferences' => {},
        'areas' => field[:areas].map { |area| area.merge('attachment_uuid' => attachment.uuid) }
      }.merge(field.slice(:title, :description).compact.stringify_keys).merge(signing_date_attributes(field))
    end

    # "datenow" is only a name in the editor, which saves it as a read-only date with the {{date}} default
    # (builder.vue). The signing form does not know the type itself.
    def signing_date_attributes(field)
      return {} unless field[:type] == 'datenow'

      { 'type' => 'date', 'readonly' => true, 'default_value' => '{{date}}' }
    end

    def build_file(doc)
      tempfile = Tempfile.new(['document', '.pdf'])
      tempfile.binmode
      tempfile.write(doc[:data])
      tempfile.rewind

      ActionDispatch::Http::UploadedFile.new(tempfile:, filename: "#{doc[:name]}.pdf",
                                             type: Templates::CreateAttachments::PDF_CONTENT_TYPE)
    end

    def parse_documents
      docs = params[:documents]

      unless docs.is_a?(Array) && docs.present?
        raise InvalidParams, 'documents is required: an array of { name, file (base64 PDF), fields }'
      end
      raise InvalidParams, "documents: at most #{MAX_DOCUMENTS}" if docs.size > MAX_DOCUMENTS

      documents = docs.each_with_index.map do |doc, index|
        object!(doc, "documents[#{index}]")

        data = decode_pdf(doc[:file], "documents[#{index}].file")

        { name: doc[:name].to_s.strip.presence || "Document #{index + 1}", data:,
          fields: parse_fields(doc[:fields], "documents[#{index}]", count_pages(data, index)) }
      end

      raise InvalidParams, "fields: at most #{MAX_FIELDS} in all" if documents.sum { |d| d[:fields].size } > MAX_FIELDS

      documents
    end

    def decode_pdf(value, at)
      raise InvalidParams, "#{at} is required: the PDF as base64" unless value.is_a?(String) && value.present?

      text = value.sub(DATA_URI_PREFIX, '').gsub(/\s+/, '')

      if text.size > (MAX_FILE_SIZE * 4 / 3) + 4
        raise InvalidParams, "#{at}: the file is larger than #{MAX_FILE_SIZE / 1.megabyte} MB"
      end

      data = begin
        Base64.strict_decode64(text)
      rescue ArgumentError
        raise InvalidParams, "#{at} is not valid base64"
      end

      raise InvalidParams, "#{at} is not a PDF" unless data.byteslice(0, 1024).to_s.include?('%PDF-')
      raise InvalidParams, "#{at}: the PDF is encrypted; send it without a password" if encrypted?(data, at)

      data
    end

    def encrypted?(data, at)
      PdfUtils.encrypted?(data)
    rescue HexaPDF::Error
      raise InvalidParams, "#{at}: the PDF cannot be read"
    end

    def count_pages(data, index)
      pages = HexaPDF::Document.new(io: StringIO.new(data)).pages.size

      raise InvalidParams, "documents[#{index}].file: the PDF cannot be read (it has no pages)" if pages.zero?

      pages
    rescue HexaPDF::Error
      raise InvalidParams, "documents[#{index}].file: the PDF cannot be read"
    end

    def parse_fields(fields, at, pages)
      return [] if fields.blank?
      raise InvalidParams, "#{at}.fields must be an array" unless fields.is_a?(Array)

      fields.each_with_index.map do |field, index|
        parse_field(field, "#{at}.fields[#{index}]", pages)
      end
    end

    def parse_field(field, at, pages)
      object!(field, at)

      type = field[:type].presence || 'text'
      areas = field[:areas]

      raise InvalidParams, "#{at}.type must be one of: #{FIELD_TYPES.join(', ')}" unless FIELD_TYPES.include?(type)
      raise InvalidParams, "#{at}.areas is required: at least one area" unless areas.is_a?(Array) && areas.present?

      {
        name: field[:name].to_s.strip,
        type:,
        role: field[:role].to_s.strip.presence,
        required: !field[:required].in?([false, 'false']),
        title: field[:title].presence&.to_s,
        description: field[:description].presence&.to_s,
        areas: areas.each_with_index.map { |area, index| parse_area(area, "#{at}.areas[#{index}]", pages) }
      }
    end

    def object!(value, at)
      return if value.is_a?(ActionController::Parameters) || value.is_a?(Hash)

      raise InvalidParams, "#{at} must be an object"
    end

    def parse_area(area, at, pages)
      object!(area, at)

      x, y, w, h = %i[x y w h].map { |key| Float(area[key], exception: false) }
      page = Integer(area[:page].to_s, exception: false)

      unless [x, y, w, h].all? { |v| v&.between?(0, 1) } && w.positive? && h.positive? &&
             x + w <= 1.0001 && y + h <= 1.0001
        raise InvalidParams, "#{at}: x, y, w and h must be fractions of the page (0 to 1) from the top-left " \
                             'corner, with w and h above 0 and the whole area on the page'
      end
      raise InvalidParams, "#{at}.page must be a page number from 1 to #{pages}" unless page&.between?(1, pages)

      { 'x' => x, 'y' => y, 'w' => w, 'h' => h, 'page' => page - 1 }
    end
  end
end
