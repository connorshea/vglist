# frozen_string_literal: true

class Mutations::Mcp::ApproveMcpAuthorization < Mutations::BaseMutation
  description "Answer an MCP client's (claude.ai's or ChatGPT's) OAuth authorization request from the consent page. Returns the URL to send the browser back to, with an authorization code if the user approved. Only admins can use the MCP server for now."

  argument :client_id, String, required: true, description: "The `client_id` query parameter of the authorization request."
  argument :redirect_uri, String, required: true, description: "The `redirect_uri` query parameter."
  argument :response_type, String, required: true, description: "The `response_type` query parameter. Must be `code`."
  argument :code_challenge, String, required: true, description: "The PKCE `code_challenge` query parameter."
  argument :code_challenge_method, String, required: true, description: "The `code_challenge_method` query parameter. Must be `S256`."
  argument :state, String, required: false, description: "The `state` query parameter, passed back to the client unchanged."
  argument :resource, String, required: false, description: "The `resource` query parameter. If given, must be the MCP server's URL."
  argument :approve, Boolean, required: true, description: "Whether the user approved the request. If false, the client is told access was denied."

  field :redirect_url, String, null: true, description: "Where to send the browser next. `null` if there are errors, in which case the browser must not be redirected."
  field :errors, [String], null: false, description: "Why the request can't be answered."

  def resolve(client_id:, redirect_uri:, response_type:, code_challenge:, code_challenge_method:, approve:, state: nil, resource: nil)
    user = context[:current_user]
    raise GraphQL::ExecutionError, "You must be logged in to connect an app." if user.nil?

    error = McpOauth.authorization_request_error(
      client_id: client_id,
      redirect_uri: redirect_uri,
      response_type: response_type,
      code_challenge: code_challenge,
      code_challenge_method: code_challenge_method,
      resource: resource
    )
    return { redirect_url: nil, errors: [error] } if error

    return { redirect_url: McpOauth.redirect_url(redirect_uri, error: 'access_denied', state: state), errors: [] } unless approve

    return { redirect_url: nil, errors: ["The vglist MCP server is only available to admins right now."] } unless McpPolicy.new(user).use?

    _grant, code = McpGrant.create_with_code!(
      user: user,
      client_id: client_id,
      redirect_uri: redirect_uri,
      code_challenge: code_challenge,
      scope: McpOauth::SCOPE
    )

    { redirect_url: McpOauth.redirect_url(redirect_uri, code: code, state: state), errors: [] }
  end
end
