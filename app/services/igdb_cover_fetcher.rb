# frozen_string_literal: true

# Downloads an IGDB cover at its original, full resolution, falling back to
# the 1080p size when the original is too big to attach as a game cover.
class IgdbCoverFetcher
  ORIGINAL_SIZE = '/t_original/'
  FALLBACK_SIZE = '/t_1080p/'

  # @param url [String] a cover URL using the t_original size.
  # @return [RemoteImageFetcher::Image]
  # @raise [RemoteImageFetcher::Error]
  def self.fetch(url)
    fallback_url = url.sub(ORIGINAL_SIZE, FALLBACK_SIZE)
    return RemoteImageFetcher.fetch(url) if fallback_url == url

    begin
      image = RemoteImageFetcher.fetch(url)
    rescue RemoteImageFetcher::TooLargeError
      return RemoteImageFetcher.fetch(fallback_url)
    end
    return image if image.io.size < Game::MAX_COVER_SIZE

    image.close
    RemoteImageFetcher.fetch(fallback_url)
  end
end
