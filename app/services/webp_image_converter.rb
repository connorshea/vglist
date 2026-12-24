# frozen_string_literal: true

require 'tempfile'

# Converts a downloaded WebP image to a format game covers accept.
#
# Covers can only be PNG or JPEG (see `variable_content_types`), but some
# upstream sources, IGDB among them, now hand out WebP files, even at URLs
# that end in ".jpg". Those would fail the cover's content type validation,
# so the cover import tasks convert them first:
#
# - an image with transparency becomes a PNG, so the transparency is kept,
# - anything else becomes a JPEG, which is much smaller than a PNG for the
#   photo-like artwork covers usually are.
#
# Only the libvips WebP *file* loader is enabled for this (see
# `config/initializers/vips.rb`). Uploads are still limited to PNG and JPEG by
# their content type validations, which sniff the real bytes, so this doesn't
# widen what users can upload.
class WebpImageConverter
  class Error < StandardError; end

  JPEG_QUALITY = 90

  # @param io [IO] the downloaded file, rewound.
  # @return [Boolean] whether the bytes are a WebP image (RIFF....WEBP).
  def self.webp?(io)
    header = io.read(12).to_s
    io.rewind
    header.bytesize == 12 && header.start_with?('RIFF') && header.byteslice(8, 4) == 'WEBP'
  end

  # @param path [String] the WebP file to convert.
  # @return [Array(Tempfile, String)] the converted, rewound file and its
  #   extension ("png" or "jpg").
  # @raise [WebpImageConverter::Error] if libvips can't read or write it.
  def self.convert(path)
    image = Vips::Image.new_from_file(path, access: :sequential)
    extension = image.has_alpha? ? 'png' : 'jpg'

    tempfile = Tempfile.new(['vglist-cover', ".#{extension}"])
    tempfile.binmode
    begin
      if extension == 'png'
        image.pngsave(tempfile.path)
      else
        image.jpegsave(tempfile.path, Q: JPEG_QUALITY)
      end
    rescue StandardError
      tempfile.close!
      raise
    end

    tempfile.rewind
    [tempfile, extension]
  rescue Vips::Error => e
    raise Error, "Could not convert WebP image: #{e.message.strip}"
  end
end
