require "minitest/autorun"
require_relative "update_spacex_x_cache"

class UpdateSpaceXXCacheTest < Minitest::Test
  LINK = "starship-flight-tests"
  TITLE = "Starship Flights"
  FLIGHTS = { "title" => TITLE, "link" => LINK, "media" => [{ "title" => "Flight 1" }] }

  def get_json(url)
    response = @responses.fetch(url) { flunk "Unexpected request to #{url}" }
    raise response if response.is_a?(Exception)

    response
  end

  def log(_message)
  end

  def test_finds_flights_by_link_without_requesting_the_missing_endpoint
    @responses = { PLAYLISTS_URL => [FLIGHTS.merge("link" => "starship"), FLIGHTS] }
    assert_equal FLIGHTS, playlist_for(fetch_playlists, LINK, TITLE, nil)
  end

  def test_tries_individual_endpoint_if_index_fails
    @responses = { PLAYLISTS_URL => RuntimeError.new("HTTP 503"), "#{PLAYLISTS_URL}/#{LINK}" => FLIGHTS }
    assert_equal FLIGHTS, playlist_for(fetch_playlists, LINK, TITLE, nil)
  end

  def test_reuses_previous_playlist_if_index_is_incomplete_and_endpoint_returns_404
    @responses = { "#{PLAYLISTS_URL}/#{LINK}" => RuntimeError.new("HTTP 404") }
    assert_equal FLIGHTS, playlist_for([FLIGHTS.merge("media" => [])], LINK, TITLE, FLIGHTS)
  end

  def test_first_run_keeps_launch_snapshot_decodable_when_playlists_are_missing
    @responses = { "#{PLAYLISTS_URL}/#{LINK}" => RuntimeError.new("HTTP 404") }
    assert_equal FLIGHTS.merge("media" => []), playlist_for([], LINK, TITLE, nil)
  end
end
