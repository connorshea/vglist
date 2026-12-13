# frozen_string_literal: true

require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot. This eager loads most of Rails and
  # your application in memory, allowing both threaded web servers
  # and those relying on copy on write to perform better.
  # Rake tasks automatically ignore this option for performance.
  config.eager_load = true

  # YJIT is on by default (config.load_defaults enables it). Set YJIT_ENABLED
  # to "false" on the API service to boot without it, e.g. to compare request
  # times in the minutes after a deploy with and without the JIT.
  config.yjit = ENV.fetch('YJIT_ENABLED', 'true') != 'false'

  # Full error reports are disabled and caching is turned on.
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true

  # Ensures that a master key has been made available in ENV["RAILS_MASTER_KEY"], config/master.key, or an environment
  # key such as config/credentials/production.key. This key is used to decrypt credentials (and other encrypted files).
  config.require_master_key = true

  # Disable serving static files from the `/public` folder by default since
  # Apache or NGINX already handles this.
  config.public_file_server.enabled = ENV['RAILS_SERVE_STATIC_FILES'].present?

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = 'http://assets.example.com'

  # Specifies the header that your server uses for sending files.
  # config.action_dispatch.x_sendfile_header = 'X-Sendfile' # for Apache
  # config.action_dispatch.x_sendfile_header = 'X-Accel-Redirect' # for NGINX

  # Store uploaded files in Cloudflare R2, served publicly from
  # files.vglist.co (see config/storage.yml for options).
  config.active_storage.service = :r2

  # Proxy storage requests directly to the storage provider rather than using a redirect.
  # config.active_storage.resolve_model_to_route = :rails_storage_proxy

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Enable being added to the Strict-Transport-Security preload list.
  # Exclude the healthcheck path from SSL redirect so the platform's internal
  # healthcheck (which hits the container directly over HTTP) gets a 200.
  config.ssl_options = {
    hsts: { preload: true },
    redirect: { exclude: ->(request) { request.path == "/health" } }
  }

  # App Platform probes the health check every few seconds. Don't log those
  # requests (the "Started", "Processing by" and "Completed" lines), which the
  # Sentry logger patch would otherwise forward and which made up about half
  # of the logs sent to Sentry. Errors are still logged.
  config.silence_healthcheck_path = "/health"

  # "info" includes generic and useful information about system operation, but avoids logging too much
  # information to avoid inadvertent exposure of personally identifiable information (PII). If you
  # want to log everything, set the level to "debug".
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prepend all log lines with the following tags.
  config.log_tags = [:request_id]

  # TODO: Use memcached for caching things, this doesn't share a cache between processes.
  # Keep the cache in-memory, up to 64 megabytes of cached content.
  config.cache_store = :memory_store, { size: 64.megabytes }

  # Reject GraphQL operations the SPA doesn't send. Set
  # GRAPHQL_OPERATION_ALLOWLIST=false to turn this off in an emergency.
  config.x.graphql_operation_allowlist = ENV['GRAPHQL_OPERATION_ALLOWLIST'] != 'false'

  # Jobs run in-process on the async adapter. Its pool defaults to
  # Concurrent.processor_count threads, which inside a container is the host's
  # core count, not the instance's 1 vCPU. A page of covers without stored
  # variants then queued a dozen ActiveStorage::TransformJobs (see
  # ReadyVariant) that all ran at once, each taking 8-11 s, and starved the
  # Puma threads serving requests. Run one job at a time per worker instead.
  config.active_job.queue_adapter = ActiveJob::QueueAdapters::AsyncAdapter.new(max_threads: 1)
  # Use a real queuing backend for Active Job (and separate queues per environment).
  # config.active_job.queue_adapter     = :resque
  # config.active_job.queue_name_prefix = "vglist_production"

  # Disable caching for Action Mailer templates even if Action Controller
  # caching is enabled.
  config.action_mailer.perform_caching = false

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  config.action_mailer.raise_delivery_errors = true

  # NOTE: This is also used to set default_url_options for the whole rails app in another initializer.
  # Be careful if you touch it.
  # API_HOST should be the backend/API domain (e.g. api.vglist.co) so that
  # Devise email links (confirmation, password reset) route through Rails.
  config.action_mailer.default_url_options = { host: ENV.fetch('API_HOST', 'vglist.co'), protocol: 'https' }

  config.action_mailer.default_options = {
    from: "vglist <noreply@mail.vglist.co>"
  }

  # Send email from AWS SES.
  config.action_mailer.smtp_settings = {
    address: "email-smtp.us-west-2.amazonaws.com",
    port: 587,
    user_name: ENV["SES_SMTP_USERNAME"],
    password: ENV["SES_SMTP_PASSWORD"],
    authentication: :login,
    enable_starttls_auto: true
  }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Report deprecations to registered listeners (sentry, generally).
  config.active_support.report_deprecations = :report

  # Report disallowed deprecations.
  config.active_support.disallowed_deprecation = :report

  # Tell Active Support which deprecation messages to disallow.
  config.active_support.disallowed_deprecation_warnings = []

  # Use default logging formatter so that PID and timestamp are not suppressed.
  config.log_formatter = ::Logger::Formatter.new

  # Use a different logger for distributed setups.
  # require "syslog/logger"
  # config.logger = ActiveSupport::TaggedLogging.new(Syslog::Logger.new 'app-name')

  if ENV["RAILS_LOG_TO_STDOUT"].present?
    logger           = ActiveSupport::Logger.new($stdout)
    logger.formatter = config.log_formatter
    config.logger    = ActiveSupport::TaggedLogging.new(logger)
  end

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Inserts middleware to perform automatic connection switching.
  # The `database_selector` hash is used to pass options to the DatabaseSelector
  # middleware. The `delay` is used to determine how long to wait after a write
  # to send a subsequent read to the primary.
  #
  # The `database_resolver` class is used by the middleware to determine which
  # database is appropriate to use based on the time delay.
  #
  # The `database_resolver_context` class is used by the middleware to set
  # timestamps for the last write to the primary. The resolver uses the context
  # class timestamps to determine how long to wait before reading from the
  # replica.
  #
  # By default Rails will store a last write timestamp in the session. The
  # DatabaseSelector middleware is designed as such you can define your own
  # strategy for connection switching and pass that into the middleware through
  # these configuration options.
  # config.active_record.database_selector = { delay: 2.seconds }
  # config.active_record.database_resolver = ActiveRecord::Middleware::DatabaseSelector::Resolver
  # config.active_record.database_resolver_context = ActiveRecord::Middleware::DatabaseSelector::Resolver::Session
end
