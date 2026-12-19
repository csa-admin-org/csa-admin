# frozen_string_literal: true

require "test_helper"

class Support::ForwardedQuoteTest < ActiveSupport::TestCase
  test "wraps an outlook forward as markdown quotes" do
    text = <<~TEXT
      Salut Thibaud, j’ai reçu ce courriel.

      Gérard

      De : Acme CSA [mailto:info@acme.test]
      Envoyé : samedi 25 mai 2024 05:18
      À : member@example.test
      Objet : Email rejeté (HardBounce)

      L'email a été rejeté.
    TEXT

    wrapped = Support::ForwardedQuote.wrap(text)

    assert_includes wrapped, "Salut Thibaud"
    assert_includes wrapped, "> De : Acme CSA [mailto:info@acme.test]"
    assert_includes wrapped, "> Objet : Email rejeté (HardBounce)"
    assert_includes wrapped, "> L'email a été rejeté."
    refute_includes wrapped.lines.first, ">"
  end

  test "unmashes a glued origine header" do
    text = "Bonne journée.\nAlex\n---------- Message d'origine ----------De : Acme CSA <info@acme.test>À : alex@example.testDate : 07.05.2026 11:08 CESTSujet : Nouvelle réinscription"

    wrapped = Support::ForwardedQuote.wrap(text)

    assert_includes wrapped, "> ---------- Message d'origine ----------"
    assert_includes wrapped, "> De : Acme CSA <info@acme.test>"
    assert_includes wrapped, "> À : alex@example.test"
    assert_includes wrapped, "> Sujet : Nouvelle réinscription"
  end

  test "wraps an apple-mail cited original" do
    text = "Here is the answer\n\nOn Mon, Jane Doe <jane@org.ch> wrote:\nHello"

    wrapped = Support::ForwardedQuote.wrap(text)

    assert_includes wrapped, "Here is the answer"
    assert_includes wrapped, "> On Mon, Jane Doe <jane@org.ch> wrote:"
    assert_includes wrapped, "> Hello"
  end

  test "wraps an apple-mail curly-quoted cite" do
    text = "Here is the answer\n\n\u201cOn 4 Oct 2026, at 23:52, Jane Doe <jane@org.ch> wrote:\nHello"

    wrapped = Support::ForwardedQuote.wrap(text)

    assert_includes wrapped, "Here is the answer"
    assert_includes wrapped, "> \u201cOn 4 Oct 2026, at 23:52, Jane Doe <jane@org.ch> wrote:"
    assert_includes wrapped, "> Hello"
  end

  test "body strips the apple-mail cite header and wrapping quotes" do
    quoted = "\u201cOn 4 Oct 2026, at 23:52, Jane Doe <jane@org.ch> wrote:\nHello\u201d"

    assert_equal "Hello", Support::ForwardedQuote.body(quoted)
  end

  test "body strips leading quote prefixes and trailing object replacement characters" do
    quoted = [
      "On 19 Dec 2026, at 19:10, jane@example.test wrote:",
      "> Dear Support,",
      "> ",
      "> Do you see why this failed?",
      "> ",
      "> > Earlier note",
      "> ",
      "> Greetings",
      "> ",
      "\uFFFC"
    ].join("\n")

    body = Support::ForwardedQuote.body(quoted)

    assert_equal "Dear Support,\n\nDo you see why this failed?\n\n> Earlier note\n\nGreetings", body
    assert_not_includes body, "\uFFFC"
    html = Support::MessageFormat.to_html(body)
    assert_includes html, "<p>Dear Support,</p>"
    assert_includes html, "<blockquote>\n  <p>Earlier note</p>\n</blockquote>"
  end

  test "leaves a message without a forward alone" do
    text = "Salut Thibaud,\njuste une question sur les paniers."

    assert_equal text, Support::ForwardedQuote.wrap(text)
  end

  test "original? detects forwarded headers" do
    assert Support::ForwardedQuote.original?("De : Rage de Vert\nEnvoyé : samedi\nObjet : Bounce")
    assert Support::ForwardedQuote.original?("---------- Message d'origine ----------\nDe : A")
    refute Support::ForwardedQuote.original?("On 24 Jun 2026, at 20:53, Jane wrote:\nHello")
    refute Support::ForwardedQuote.original?("Own hop\n\nAm Dienstag, hat <info@org.ch> geschrieben:\nleftover")
  end
end
