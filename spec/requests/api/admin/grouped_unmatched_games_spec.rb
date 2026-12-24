# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "Grouped Unmatched Games API", type: :request do
  describe "Query for data on UnmatchedGame entries" do
    context 'when signed in as a normal user' do
      let(:user) { create(:confirmed_user) }
      let(:access_token) { JwtService.encode(user) }
      let(:unmatched_games) { create_list(:unmatched_game, 3, name: 'Half-Life', external_service_id: '123') }
      let(:unmatched_game1) { create(:unmatched_game, name: 'Half-Life 2', external_service_id: '124') }
      let(:query_string) do
        <<-GRAPHQL
          query {
            groupedUnmatchedGames {
              nodes {
                externalServiceId
                externalServiceName
                name
                count
              }
            }
          }
        GRAPHQL
      end

      it "returns basic data for unmatched games entries" do
        unmatched_games
        unmatched_game1

        result = api_request(query_string, token: access_token)

        expect(result.graphql_dig(:grouped_unmatched_games, :nodes).length).to eq(2)
        expect(result.graphql_dig(:grouped_unmatched_games, :nodes)).to include(
          {
            externalServiceId: unmatched_game1.external_service_id,
            externalServiceName: 'STEAM',
            name: unmatched_game1.name,
            count: 1
          },
          {
            externalServiceId: '123',
            externalServiceName: 'STEAM',
            name: 'Half-Life',
            count: 3
          }
        )
      end

      it "pages through games with the same count without repeating or skipping any" do
        create(:unmatched_game, name: 'C', external_service_id: '3')
        create(:unmatched_game, name: 'A', external_service_id: '1')
        create(:unmatched_game, name: 'B', external_service_id: '2')
        page_query = <<-GRAPHQL
          query($after: String) {
            groupedUnmatchedGames(first: 2, after: $after) {
              nodes { externalServiceId }
              pageInfo { hasNextPage endCursor }
            }
          }
        GRAPHQL

        first_page = api_request(page_query, token: access_token).graphql_dig(:grouped_unmatched_games)
        second_page = api_request(page_query, token: access_token, variables: { after: first_page.dig(:pageInfo, :endCursor) }).graphql_dig(:grouped_unmatched_games)

        expect((first_page[:nodes] + second_page[:nodes]).pluck(:externalServiceId)).to eq(['1', '2', '3'])
      end

      describe "searching" do
        let(:search_query) do
          <<-GRAPHQL
            query($search: String) {
              groupedUnmatchedGames(search: $search) {
                nodes { externalServiceId name }
              }
            }
          GRAPHQL
        end

        def search_ids(search)
          api_request(search_query, token: access_token, variables: { search: search })
            .graphql_dig(:grouped_unmatched_games, :nodes)
            .pluck(:externalServiceId)
        end

        before(:each) do
          create(:unmatched_game, name: 'Portal Playtest', external_service_id: '400')
          create(:unmatched_game, name: 'Portal 2 BETA', external_service_id: '620')
          create(:unmatched_game, name: 'Half-Life', external_service_id: '70')
        end

        it "matches part of the name, case-insensitively" do
          expect(search_ids('beta')).to eq(['620'])
          expect(search_ids('Portal')).to contain_exactly('400', '620')
        end

        it "matches an exact external service ID" do
          expect(search_ids('70')).to eq(['70'])
        end

        it "treats LIKE wildcards literally" do
          expect(search_ids('%')).to eq([])
          expect(search_ids('_')).to eq([])
        end

        it "matches names that only some of the grouped entries have" do
          create(:unmatched_game, name: 'Half-Life Playtest', external_service_id: '70')
          expect(search_ids('playtest')).to contain_exactly('400', '70')
        end

        it "returns everything for a blank search" do
          expect(search_ids('  ')).to contain_exactly('400', '620', '70')
        end
      end
    end
  end
end
