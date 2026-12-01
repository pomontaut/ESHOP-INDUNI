require "net/http"
require "json"

# Estimation du temps nécessaire pour aller chercher une commande au dépôt d'un
# fournisseur (« Enlèvement ») : aller + temps de chargement + retour au chantier.
#
# - Géocodage : API publique geo.admin.ch (swisstopo, sans clé), résultat en cache.
# - Trafic : si GOOGLE_MAPS_API_KEY est définie, Google Routes API (trafic en
#   temps réel pour l'aller, prévisionnel pour le retour = heure d'arrivée au
#   dépôt + chargement). Sinon : estimation SANS trafic (distance à vol d'oiseau
#   × coefficient routier / vitesse moyenne), signalée comme telle.
class PickupEstimate
  LOADING_MINUTES = 15
  ROAD_FACTOR = 1.35   # détour routier moyen par rapport à la ligne droite [H]
  AVG_SPEED_KMH = 50.0 # vitesse moyenne tous réseaux confondus, sans trafic [H]
  GEOCODE_URL = "https://api3.geo.admin.ch/rest/services/api/SearchServer".freeze
  ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes".freeze

  class Error < StandardError; end

  def self.call(depot_address:, chantier_address:, loading_minutes: LOADING_MINUTES, now: Time.current)
    new(depot_address, chantier_address, loading_minutes, now).call
  end

  def initialize(depot_address, chantier_address, loading_minutes, now)
    @depot_address = depot_address.to_s.strip
    @chantier_address = chantier_address.to_s.strip
    @loading = loading_minutes.to_i
    @now = now
  end

  def call
    raise Error, "Adresse du dépôt non renseignée." if @depot_address.blank?
    raise Error, "Adresse du chantier non renseignée." if @chantier_address.blank?

    depot = self.class.geocode(@depot_address) or raise Error, "Adresse du dépôt introuvable."
    site = self.class.geocode(@chantier_address) or raise Error, "Adresse du chantier introuvable."

    if self.class.api_key.present?
      go, meters = self.class.drive_seconds(site, depot, @now)
      back, = self.class.drive_seconds(depot, site, @now + go + @loading * 60) if go
      source = "google_traffic"
    end
    km = self.class.crow_km(site, depot) * ROAD_FACTOR
    if go && back && meters
      km = meters / 1000.0
    else
      go = back = (km / AVG_SPEED_KMH * 3600).round
      source = "estimation"
    end
    go_min = (go / 60.0).ceil
    back_min = (back / 60.0).ceil
    {
      aller_min: go_min, retour_min: back_min, chargement_min: @loading,
      total_min: go_min + back_min + @loading,
      distance_km: km.round(1),
      depot_address: @depot_address, chantier_address: @chantier_address,
      source: source
    }
  end

  def self.api_key = ENV["GOOGLE_MAPS_API_KEY"]

  # => [lat, lon] ou nil
  def self.geocode(address)
    Rails.cache.fetch("pickup_geocode/#{address.downcase.squish}", expires_in: 30.days, skip_nil: true) do
      uri = URI(GEOCODE_URL)
      uri.query = URI.encode_www_form(searchText: address, type: "locations", origins: "address", limit: 1, sr: 4326)
      res = http_get(uri)
      attrs = JSON.parse(res.body).dig("results", 0, "attrs") if res.is_a?(Net::HTTPSuccess)
      [ attrs["lat"].to_f, attrs["lon"].to_f ] if attrs && attrs["lat"] && attrs["lon"]
    end
  rescue StandardError => e
    Rails.logger.warn("PickupEstimate.geocode: #{e.class} #{e.message}")
    nil
  end

  # [durée en secondes, distance en mètres] (trafic Google), ou nil en cas d'échec.
  def self.drive_seconds(from, to, depart_at)
    pt = ->(c) { { location: { latLng: { latitude: c[0], longitude: c[1] } } } }
    body = { origin: pt.(from), destination: pt.(to), travelMode: "DRIVE",
             routingPreference: "TRAFFIC_AWARE", departureTime: [ depart_at, Time.current + 5 ].max.utc.iso8601 }
    uri = URI(ROUTES_URL)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = http.read_timeout = 6
    req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json",
                              "X-Goog-Api-Key" => api_key, "X-Goog-FieldMask" => "routes.duration,routes.distanceMeters")
    req.body = body.to_json
    res = http.request(req)
    return nil unless res.is_a?(Net::HTTPSuccess)
    route = JSON.parse(res.body).dig("routes", 0) or return nil
    secs = route["duration"].to_s.to_i
    secs.positive? ? [ secs, route["distanceMeters"] ] : nil
  rescue StandardError => e
    Rails.logger.warn("PickupEstimate.drive_seconds: #{e.class} #{e.message}")
    nil
  end

  def self.crow_km(a, b)
    rad = Math::PI / 180
    dlat = (b[0] - a[0]) * rad
    dlon = (b[1] - a[1]) * rad
    h = Math.sin(dlat / 2)**2 + Math.cos(a[0] * rad) * Math.cos(b[0] * rad) * Math.sin(dlon / 2)**2
    6371.0 * 2 * Math.asin(Math.sqrt(h))
  end

  def self.http_get(uri)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = http.read_timeout = 6
    http.request(Net::HTTP::Get.new(uri))
  end
end
