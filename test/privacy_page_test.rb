# frozen_string_literal: true

require "test_helper"

# /privacy/: the privacy policy Google requires before the "Pingback Podcast"
# OAuth app (used by bin/episode to manage the YouTube channel) can be
# published. It names every third party the site loads, and what the Google
# app does with YouTube data.
class PrivacyPageTest < SiteTest
  def test_privacy_page_exists_with_a_description
    doc = page("/privacy/")
    assert_match(/privacy/i, doc.at_css("h1")&.text.to_s)
    refute_empty doc.at_css('meta[name="description"]')&.[]("content").to_s
  end

  def test_names_every_third_party_the_site_loads
    text = page("/privacy/").text
    ["Cloudflare Web Analytics", "Google Fonts", "Buzzsprout", "youtube-nocookie.com"].each do |name|
      assert_includes text, name
    end
  end

  def test_explains_the_youtube_api_use_and_google_policy
    doc = page("/privacy/")
    assert_match(/YouTube API Services/, doc.text)
    assert doc.at_css('a[href="https://www.youtube.com/t/terms"]'), "links YouTube's Terms of Service"
    assert doc.at_css('a[href="https://policies.google.com/privacy"]'), "links Google's Privacy Policy"
    assert doc.at_css('a[href="https://myaccount.google.com/permissions"]'), "says how to revoke access"
  end

  def test_footer_links_to_it_but_the_main_nav_does_not
    doc = page("/")
    assert doc.at_css('.site-footer a[href="/privacy/"]'), "footer link"
    refute doc.at_css('.site-header a[href="/privacy/"]'), "not in the main nav"
  end
end
