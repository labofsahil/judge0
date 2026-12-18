class SessionsController < ActionController::API
  before_action :verify_ip_address
  before_action :authenticate_request
  before_action :authorize_request, only: [:authorize]

  def authenticate
    head :ok
  end

  def authorize
    head :ok
  end

  private

  def verify_ip_address
    disallowed = self.class.disallowed_ip_addresses
    allowed = self.class.allowed_ip_addresses
    remote_ip = request.remote_ip

    head :forbidden if disallowed.include?(remote_ip)
    head :forbidden if allowed.present? && !allowed.include?(remote_ip)
  end

  def authenticate_request
    head :unauthorized if unauthorized_token?(ENV["AUTHN_TOKEN"], ENV["AUTHN_HEADER"])
  end

  def authorize_request
    authz_token = ENV["AUTHZ_TOKEN"].to_s.strip
    head :forbidden unless authz_token.present?
    head :forbidden if unauthorized_token?(authz_token, ENV["AUTHZ_HEADER"])
  end

  def check_maintenance
    if Config::MAINTENANCE_MODE
      render json: {
        error: ENV["MAINTENANCE_MESSAGE"]
      }, status: :service_unavailable
    end
  end

  def unauthorized_token?(token, header)
    token = token.to_s.strip
    return false if token.empty?

    header = header.to_s
    provided_token = (request.headers[header] || params[header]).to_s
    token.split.each do |value|
      return false if ActiveSupport::SecurityUtils.secure_compare(value, provided_token)
    end
    true
  end

  def self.disallowed_ip_addresses
    @disallowed_ip_addresses ||= (ENV["DISALLOW_IP"].to_s.split - ENV["ALLOW_IP"].to_s.split).to_set.freeze
  end

  def self.allowed_ip_addresses
    @allowed_ip_addresses ||= (ENV["ALLOW_IP"].to_s.split - ENV["DISALLOW_IP"].to_s.split).to_set.freeze
  end
end
