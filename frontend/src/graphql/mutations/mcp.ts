import gql from "graphql-tag";

// Answering claude.ai's OAuth request on the /oauth/authorize consent page.
export const APPROVE_MCP_AUTHORIZATION = gql`
  mutation ApproveMcpAuthorization(
    $clientId: String!
    $redirectUri: String!
    $responseType: String!
    $codeChallenge: String!
    $codeChallengeMethod: String!
    $state: String
    $resource: String
    $approve: Boolean!
  ) {
    approveMcpAuthorization(
      clientId: $clientId
      redirectUri: $redirectUri
      responseType: $responseType
      codeChallenge: $codeChallenge
      codeChallengeMethod: $codeChallengeMethod
      state: $state
      resource: $resource
      approve: $approve
    ) {
      redirectUrl
      errors
    }
  }
`;

// Disconnecting claude.ai in Settings › MCP.
export const DISCONNECT_MCP_CONNECTION = gql`
  mutation DisconnectMcpConnection($id: ID!) {
    disconnectMcpConnection(id: $id) {
      disconnected
    }
  }
`;
