# frozen_string_literal: true

class User < ApplicationRecord
  extend FriendlyId
  include PgSearch::Model
  include GlobalSearchable
  include Searchable

  after_create :on_user_creation

  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable,
         :confirmable, :trackable

  has_many :game_purchases, dependent: :destroy
  has_many :games, through: :game_purchases

  # Relationship to FavoriteGame records.
  has_many :favorite_games, dependent: :destroy
  # Relationship to the _Game_ records that the user has favorited.
  has_many :favorited_games,
    through: :favorite_games,
    source: :game

  # Users can follow other users.
  has_many :active_relationships,
    class_name: 'Relationship',
    foreign_key: 'follower_id',
    inverse_of: :follower,
    dependent: :destroy
  has_many :following, through: :active_relationships, source: :followed

  # Users can also be followed by other users.
  has_many :passive_relationships,
    class_name: 'Relationship',
    foreign_key: 'followed_id',
    inverse_of: :followed,
    dependent: :destroy
  has_many :followers, through: :passive_relationships, source: :follower

  # Users have activity feed events.
  # New events
  has_many :new_events, class_name: 'Views::NewEvent'
  has_many :game_purchase_events, class_name: 'Events::GamePurchaseEvent', dependent: :destroy
  has_many :relationship_events, class_name: 'Events::RelationshipEvent', dependent: :destroy
  has_many :favorite_game_events, class_name: 'Events::FavoriteGameEvent', dependent: :destroy

  # Users have an event for their creation (user is the eventable).
  has_many :user_events, foreign_key: :eventable_id, inverse_of: :eventable, class_name: 'Events::UserEvent', dependent: :destroy

  # Users create wikidata and steam blocklist entries.
  # We want to keep the entry even if the user that created it is deleted.
  has_many :wikidata_blocklists, dependent: :nullify
  has_many :steam_blocklists, dependent: :nullify

  # External accounts, e.g. Steam. Can be changed to a has_many association if
  # other external account types are added later.
  has_one :external_account, dependent: :destroy

  # Passkeys the user can sign in with.
  has_many :webauthn_credentials, dependent: :delete_all
  has_many :webauthn_challenges, dependent: :delete_all
  # MCP clients (claude.ai, ChatGPT) connected with OAuth.
  has_many :mcp_grants, dependent: :delete_all

  # Only use one of the pre-set sizes for these images.
  AVATAR_SIZES = {
    small: [80, 80],
    medium: [150, 150],
    large: [300, 300]
  }.freeze

  has_one_attached :avatar do |attachable|
    # resize_to_fill scales and center-crops to exactly the target dimensions,
    # which is libvips-compatible (unlike ImageMagick's gravity/crop options).
    # `preprocessed: true` generates each variant in a background job right
    # after upload, rather than on the first request that shows the avatar.
    attachable.variant :small, resize_to_fill: AVATAR_SIZES[:small], preprocessed: true
    attachable.variant :medium, resize_to_fill: AVATAR_SIZES[:medium], preprocessed: true
    attachable.variant :large, resize_to_fill: AVATAR_SIZES[:large], preprocessed: true
  end

  friendly_id :username, use: [:slugged, :finders]

  # Sort by most games owned.
  scope :most_games, -> {
    left_joins(:game_purchases)
      .group(:id)
      .order(Arel.sql('count(game_purchases.user_id) desc nulls last'))
  }

  # Sort by most followers.
  scope :most_followers, -> {
    left_joins(:passive_relationships)
      .group(:id)
      .order(Arel.sql('count(relationships.followed_id) desc nulls last'))
  }

  # Users whose profiles anyone can see, i.e. the first clause of
  # UserPolicy#user_profile_is_visible?. Use this for listings that are the same
  # for every viewer; use `visible_to` when the viewer's own carve-outs apply.
  scope :public_and_unbanned, -> { where(privacy: :public_account, banned: false) }

  # Users whose profiles the given viewer is allowed to see. This must stay in
  # sync with UserPolicy#user_profile_is_visible?, and exists so that queries
  # returning many users' records (e.g. the activity feed) can apply the same
  # rule in SQL instead of re-deriving it.
  scope :visible_to, ->(viewer) {
    next all if viewer&.admin?

    visible = public_and_unbanned
    next visible if viewer.nil?

    # A viewer can always see themselves, and can see users that follow them
    # (unless those users have been banned), even if those accounts are private.
    #
    # The follower check reads follower_id off `relationships` directly rather
    # than going through the `followers` association, which would join `users`
    # a second time; that join makes the planner seq scan the whole users table
    # instead of probing it by primary key.
    visible.or(where(id: viewer.id))
           .or(where(banned: false, id: viewer.passive_relationships.select(:follower_id)))
  }

  # Users have roles that can be used to define what actions they're allowed
  # to perform. Default should be 'member'.
  enum :role, { member: 0, moderator: 1, admin: 2 }

  # Account privacy
  enum :privacy, {
    public_account: 0,
    private_account: 1
  }

  validates :username,
    # Username is required
    presence: true,
    # Must be between 3 and 20 characters
    length: { minimum: 3, maximum: 20 },
    # Allow letters, numbers, disallow _ and . at the start or end,
    # disallow _ or . next to each other or themselves.
    # Based on https://stackoverflow.com/a/51937085/7143763
    format: /\A(?=.{3,20}\z)[a-zA-Z0-9]+(?:[._][a-zA-Z0-9]+)*\z/,
    uniqueness: true

  # Validate that the username is not reserved when the user is created.
  validate :username_not_reserved, on: :create

  validates :slug,
    presence: true,
    uniqueness: true

  # Bio can be blank.
  validates :bio,
    length: { maximum: 1000 }

  # Every user must have a role.
  validates :role,
    presence: true

  # Only validate a newly attached avatar. For an existing one, the validators
  # fall back to the stored file, and spoofing protection downloads it from
  # storage on every save, even ones that don't touch the avatar.
  validates :avatar,
    attached: false,
    content_type: { in: ActiveStorage.variable_content_types, spoofing_protection: true },
    size: { less_than: 3.megabytes },
    aspect_ratio: :square,
    if: -> { attachment_changes["avatar"].present? }

  global_searchable :username
  searchable :username

  # Find the user with this email and return them if the password is correct,
  # or nil otherwise. When no user has that email, hash the password anyway
  # and discard the result, so the response time doesn't reveal whether the
  # email is registered.
  #
  # `find_for_authentication` applies Devise's `case_insensitive_keys` and
  # `strip_whitespace_keys`, so " Foo@Example.com" finds "foo@example.com"
  # (Devise downcases and strips emails on save, so that's how they're stored).
  def self.authenticate_with_password(email, password)
    user = find_for_authentication(email: email)
    return user if user&.valid_password?(password)

    Devise::Encryptor.digest(self, password) if user.nil?
    nil
  end

  # Make sure the user isn't banned when logging in with Devise.
  def active_for_authentication?
    super && !banned?
  end

  # If the user is determined to be inactive by `active_for_authentication?`,
  # this is the name of the message that will be returned.
  def inactive_message
    banned? ? :account_banned : super
  end

  # The avatar at a specific size, or the original avatar if that size hasn't
  # been created yet (it's then created in the background, see ReadyVariant).
  # @param size [Symbol] One of the keys in `User::AVATAR_SIZES`.
  # @return [ActiveStorage::VariantWithRecord, ActiveStorage::Attached::One, nil]
  #   Something that responds to `url`, or nil if there's no avatar.
  def sized_avatar(size)
    ReadyVariant.for(avatar, size)
  end

  # The user's WebAuthn user handle, generated and saved the first time it's
  # needed (when they first register a passkey). It's random rather than the
  # numeric ID so authenticators never store anything that identifies them.
  def webauthn_id!
    # update_column skips validations, so an old account that fails a newer
    # validation (e.g. a now-reserved username) can still add a passkey.
    update_column(:webauthn_id, WebAuthn.generate_user_id) if webauthn_id.nil? # rubocop:disable Rails/SkipsModelValidations
    webauthn_id
  end

  private

  # Usernames that are reserved so they cannot be used.
  RESERVED_USERNAMES = %w[
    mod moderator admin administrator
    new edit index session login logout
    sign_out sign_up sign_in search
    system username
  ].freeze

  # Validate that the username isn't reserved for use by the system.
  def username_not_reserved
    errors.add(:username, "is reserved by the system") if RESERVED_USERNAMES.include?(username.to_s.downcase)
  end

  def on_user_creation
    Events::UserEvent.create!(
      eventable_id: id,
      user_id: id,
      event_category: :new_user
    )

    # Follow User #1 by default (aka connor)
    return if id == 1 || User.where(id: 1).empty?

    Relationship.create!(
      follower_id: id,
      followed: User.find(1)
    )
  end
end
