# frozen_string_literal: true

describe 'Templates PDF API' do
  let(:account) { create(:account) }
  let(:author) { create(:user, account:) }
  let(:headers) { { 'x-auth-token': author.access_token.token } }
  let(:pdf_data) { Rails.root.join('spec/fixtures/sample-document.pdf').binread }
  let(:pdf_base64) { Base64.strict_encode64(pdf_data) }
  let(:pages) { HexaPDF::Document.new(io: StringIO.new(pdf_data)).pages.size }

  def area(**overrides)
    { x: 0.1, y: 0.8, w: 0.35, h: 0.05, page: 1 }.merge(overrides)
  end

  def request_body(fields:, **extra)
    { name: 'Test agreement', documents: [{ name: 'Agreement', file: pdf_base64, fields: }] }.merge(extra)
  end

  describe 'POST /api/templates/from_pdf' do
    it 'creates a template with one signer per role and the fields where they were placed' do
      fields = [
        { name: 'Client signature', type: 'signature', role: 'Client', areas: [area] },
        { name: 'Provider signature', type: 'signature', role: 'Provider', areas: [area(y: 0.9)] },
        { name: 'Client date', type: 'date', role: 'Client', required: false, areas: [area(x: 0.6, w: 0.2)] }
      ]

      expect do
        post '/api/templates/from_pdf', headers:, params: request_body(fields:), as: :json
      end.to change(Template, :count).by(1)

      expect(response).to have_http_status(:ok)

      template = Template.find(response.parsed_body['id'])
      attachment_uuid = template.schema.first['attachment_uuid']

      expect(template.name).to eq('Test agreement')
      expect(template.source).to eq('api')
      expect(template.shared_link).to be(false)
      expect(template.author).to eq(author)
      expect(template.submitters.pluck('name')).to eq(%w[Client Provider])
      expect(template.schema).to eq([{ 'attachment_uuid' => attachment_uuid, 'name' => 'Agreement' }])
      expect(template.documents.first.uuid).to eq(attachment_uuid)

      client_uuid, provider_uuid = template.submitters.pluck('uuid')
      by_name = template.fields.index_by { |f| f['name'] }

      expect(by_name['Client signature']).to include('type' => 'signature', 'required' => true,
                                                     'submitter_uuid' => client_uuid)
      expect(by_name['Provider signature']['submitter_uuid']).to eq(provider_uuid)
      expect(by_name['Client date']).to include('type' => 'date', 'required' => false, 'submitter_uuid' => client_uuid)
      expect(by_name['Client signature']['areas']).to eq(
        [{ 'x' => 0.1, 'y' => 0.8, 'w' => 0.35, 'h' => 0.05, 'page' => 0, 'attachment_uuid' => attachment_uuid }]
      )
      expect(response.parsed_body['fields'].size).to eq(3)
    end

    it 'saves datenow as the editor does: a read-only date that is filled with the signing date' do
      fields = [{ name: 'Date', type: 'datenow', role: 'Client', areas: [area] }]

      post '/api/templates/from_pdf', headers:, params: request_body(fields:), as: :json

      expect(response).to have_http_status(:ok)
      expect(Template.find(response.parsed_body['id']).fields.first).to include(
        'type' => 'date', 'readonly' => true, 'default_value' => '{{date}}'
      )
    end

    it 'gives a field without a role to the first signer, and makes one First Party when there are no fields' do
      unassigned = [{ name: 'Sign', type: 'signature', areas: [area] }]

      post '/api/templates/from_pdf', headers:, params: request_body(fields: unassigned), as: :json

      template = Template.find(response.parsed_body['id'])

      expect(template.submitters.size).to eq(1)
      expect(template.fields.first['submitter_uuid']).to eq(template.submitters.first['uuid'])

      post '/api/templates/from_pdf', headers:, params: request_body(fields: []), as: :json

      expect(response).to have_http_status(:ok)
      expect(Template.find(response.parsed_body['id']).fields).to eq([])
    end

    it 'ignores shared_link: a template made here is never public' do
      post '/api/templates/from_pdf', headers:, params: request_body(fields: [], shared_link: true), as: :json

      expect(response).to have_http_status(:ok)
      expect(Template.find(response.parsed_body['id']).shared_link).to be(false)
    end

    it 'refuses bad input with 422 and stores nothing' do
      not_pdf = Base64.strict_encode64('hello')
      cases = [
        [{ name: 'x' }, /documents is required/],
        [{ documents: [{ name: 'x', file: 'not base64!' }] }, /not valid base64/],
        [{ documents: [{ name: 'x', file: not_pdf }] }, /is not a PDF/],
        [{ documents: [{ name: 'x', file: Base64.strict_encode64('%PDF-1.4 junk') }] }, /cannot be read/],
        [request_body(fields: [{ type: 'cells', areas: [area] }]), /type must be one of/],
        [request_body(fields: [{ type: 'signature', areas: [] }]), /areas is required/],
        [request_body(fields: [{ type: 'signature', areas: [area(x: 120, w: 200)] }]), /fractions of the page/],
        [request_body(fields: [{ type: 'signature', areas: [area(x: 0.9, w: 0.2)] }]), /whole area on the page/],
        [request_body(fields: [{ type: 'signature', areas: [area(page: 0)] }]), /page number from 1/],
        [request_body(fields: [{ type: 'signature', areas: [area(page: pages + 1)] }]), /from 1 to #{pages}/],
        [request_body(fields: ['signature']), /must be an object/]
      ]

      cases.each do |body, message|
        expect do
          post '/api/templates/from_pdf', headers:, params: body, as: :json
        end.not_to change(Template, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body['error']).to match(message)
      end
    end

    it 'needs an API token' do
      post '/api/templates/from_pdf', params: request_body(fields: []), as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
