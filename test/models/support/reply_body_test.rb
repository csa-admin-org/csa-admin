# frozen_string_literal: true

require "test_helper"

class Support::ReplyBodyTest < ActiveSupport::TestCase
  test "prefers stripped reply" do
    assert_equal "My answer", Support::ReplyBody.extract(
      text_body: "My answer\n\nOn Mon, Jane wrote:\nHello",
      stripped: "My answer")
  end

  test "falls back to text before quote" do
    body = Support::ReplyBody.extract(
      text_body: "My answer\n\nOn Mon, Jane wrote:\nHello",
      stripped: nil)

    assert_equal "My answer", body
  end

  test "splits french quote" do
    body = Support::ReplyBody.extract(
      text_body: "Oui\n\nLe lundi, Pierre a écrit :\nBonjour",
      stripped: "")

    assert_equal "Oui", body
  end

  test "splits apple mail hat geschrieben leftover" do
    body = Support::ReplyBody.extract(
      text_body: <<~TEXT,
        I am changing now all the cycles again.

        Am Dienstag, 6. Januar 2026 um 09:30:31 +01:00, hat <info@acme.test> geschrieben:
        ah and i already received 2 emails
      TEXT
      stripped: "")

    assert_equal "I am changing now all the cycles again.", body
  end

  test "splits a glued hat geschrieben leftover" do
    body = Support::ReplyBody.extract(
      text_body: "Own hop\n\nAm Dienstag, 6. Januar 2026 um 09:16:06 +01:00, hat <info@acme.test> geschrieben:hey Thibaud",
      stripped: "")

    assert_equal "Own hop", body
  end

  test "original_from reads quoted address" do
    text = "Answer\n\nOn Mon, Jane Doe <jane@org.ch> wrote:\nHello"
    assert_equal "jane@org.ch", Support::ReplyBody.original_from(text)
  end

  test "original_from reads an apple mail curly-quoted cite" do
    text = "Answer\n\n\u201cOn 4 Oct 2026, at 23:52, Jane Doe <jane@org.ch> wrote:\nHello"
    assert_equal "jane@org.ch", Support::ReplyBody.original_from(text)
  end

  test "original returns the cited body without the header" do
    text = "Answer\n\n\u201cOn 4 Oct 2026, at 23:52, Jane Doe <jane@org.ch> wrote:\nHello"
    assert_equal "Hello", Support::ReplyBody.original(text)
  end

  test "original drops a contact card after a french sign-off" do
    text = <<~TEXT
      Here is the answer

      On Monday, Jane Doe <jane@example.test> wrote:
      Bonjour,

      Le panier de mardi n'est pas arrivé au point de dépôt.

      Cordialement,

      Camille Martin
      Responsable
      https://example.test
      12 rue des Lilas
      1200 Genève
      +33 1 23 45 67 89
      camille@example.test
    TEXT

    body = Support::ReplyBody.original(text)

    assert_includes body, "Le panier de mardi"
    assert_includes body, "Cordialement"
    assert_not_includes body, "Camille Martin"
    assert_not_includes body, "rue des Lilas"
    assert_not_includes body, "camille@example.test"
    assert_not_includes body, "23 45 67"
  end

  test "original drops a card after merci pour ton aide" do
    text = <<~TEXT
      Here is the answer

      On Monday, Jane Doe <jane@example.test> wrote:
      Bonjour,

      Le panier de mardi n'est pas arrivé au point de dépôt.

      Merci pour ton aide,

      Camille Martin
      Coordinatrice ACP2 example.test
      +33 1 23 45 67 89 - camille@example.test
    TEXT

    body = Support::ReplyBody.original(text)

    assert_includes body, "Le panier de mardi"
    assert_includes body, "Merci pour ton aide"
    assert_not_includes body, "Camille Martin"
    assert_not_includes body, "ACP2"
    assert_not_includes body, "example.test"
    assert_not_includes body, "camille@example.test"
  end

  test "original keeps a phone number written in the message" do
    text = <<~TEXT
      Here is the answer

      On Monday, Jane Doe <jane@example.test> wrote:
      Pouvez-vous m'appeler au 01 23 45 67 89 demain?
    TEXT

    assert_includes Support::ReplyBody.original(text), "01 23 45 67 89"
  end

  test "original_from reads an address after a german schrieb header" do
    text = "Antwort\n\nAm Montag schrieb Jane Doe <jane@org.ch>:\nHello"
    assert_equal "jane@org.ch", Support::ReplyBody.original_from(text)
  end

  test "original_from skips a cite without an address and reads the next hop" do
    text = "My reply\n\nOn Monday, Support wrote:\nPrevious hop\n\nOn Sunday, Jane Doe <jane@org.ch> wrote:\nHello"
    assert_equal "jane@org.ch", Support::ReplyBody.original_from(text)
  end

  test "original_from reads an outlook forwarded from header" do
    text = "Salut.\n\nDe : Jane Doe <jane@org.ch>\nEnvoyé : samedi\nObjet : Help\nHello"
    assert_equal "jane@org.ch", Support::ReplyBody.original_from(text)
  end

  test "keeps only the emoji from an infomaniak reaction" do
    text = "👍 Sam a réagi à l’e-mail\n\nRéaction envoyée avec Infomaniak Mail"

    assert_equal "👍", Support::ReplyBody.without_quote(text)
  end

  test "cuts a trailing client signature at the dash delimiter" do
    body = Support::ReplyBody.extract(
      text_body: "Nothing urgent.\n\nSam\n\n-- \nGreen Farm\nWebsite",
      stripped: "")

    assert_equal "Nothing urgent.\n\nSam", body
  end

  test "cuts at the wrap marker" do
    body = Support::ReplyBody.extract(
      text_body: "My answer\nCSA-ADMIN-REPLY-ABOVE\nquoted stuff",
      stripped: nil)

    assert_equal "My answer", body
  end

  test "strips trailing markdown quotes left in stripped reply" do
    body = Support::ReplyBody.extract(
      text_body: nil,
      stripped: "Merci :)\n\n> On Mon, Jane wrote:\n> Hello")

    assert_equal "Merci :)", body
  end

  test "cuts wrap-shaped payload at the marker and drops the quoted previous" do
    body = Support::ReplyBody.extract(
      text_body: "My answer\nCSA-ADMIN-REPLY-ABOVE\nJane, 13 Sep:\n> old thread",
      stripped: nil)

    assert_equal "My answer", body
  end

  test "keep_cited wraps the quoted original as markdown" do
    body = Support::ReplyBody.extract(
      text_body: "Here is the answer\n\nOn Mon, Jane Doe <jane@org.ch> wrote:\nHello",
      stripped: "Here is the answer",
      keep_cited: true)

    assert_includes body, "Here is the answer"
    assert_includes body, "> On Mon, Jane Doe <jane@org.ch> wrote:"
    assert_includes body, "> Hello"
  end

  test "strips a proton original message left in the stripped reply" do
    body = Support::ReplyBody.extract(
      text_body: nil,
      stripped: <<~TEXT)
        Yes super ! Merci :)
        Au plaisir !

        Arthur

        -------- Original Message --------
        On Tuesday, 09/22/26 at 13:12 CSA Admin <ticket@support.csa-admin.org> wrote:
        quoted
      TEXT

    assert_includes body, "Yes super"
    assert_includes body, "Arthur"
    assert_not_includes body, "Original Message"
    assert_not_includes body, "quoted"
  end

  test "strips a proton sent-from line and an indented sign-off" do
    body = Support::ReplyBody.extract(
      text_body: nil,
      stripped: <<~TEXT)
        Oui bien sûr !

            Arthur Pasquier
        Sent from Proton Mail for Android.
      TEXT

    assert_equal "Oui bien sûr !", body
  end

  test "uses the stripped reply when the author does not continue after a quote" do
    assert_equal "Clean answer", Support::ReplyBody.extract(
      text_body: "Clean answer\n\nextra banner the raw text still has",
      stripped: "Clean answer")
  end

  test "keeps an inline quote when the author answers after it" do
    body = Support::ReplyBody.extract(
      text_body: inline_reply("On Monday, Alex <alex@example.org> wrote:"),
      stripped: "Salut Jane,\n\nMerci pour ton retour !")

    assert_includes body, "Salut Jane,"
    assert_includes body, "> quote 1"
    assert_includes body, "answer 1"
    assert_includes body, "> quote 2"
    assert_includes body, "answer 2"
    assert_includes body, "A paragraph."
    assert_includes body, "closing"
    assert_not_includes body, "did not arrive"
    assert_not_includes body, "Example Farm"
  end

  test "keeps an inline quote ahead of a french attribution" do
    body = Support::ReplyBody.extract(
      text_body: inline_reply("Le 13 déc. 2026 à 15:34, Alex <alex@example.org> a écrit :"),
      stripped: "Salut Jane,\n\nMerci pour ton retour !")

    assert_includes body, "answer 1"
    assert_includes body, "> quote 2"
    assert_not_includes body, "a écrit"
    assert_not_includes body, "did not arrive"
  end

  test "keeps an inline quote ahead of an outlook header" do
    [
      [ "From: Alex <alex@example.org>", "Sent: Monday", "Subject: Help" ],
      [ "De : Alex <alex@example.org>", "Envoyé : lundi", "Objet : Help" ],
      [ "Von: Alex <alex@example.org>", "Gesendet: Montag", "Betreff: Help" ]
    ].each do |header|
      text = <<~TEXT
        Salut Jane,

        > quote 1
        answer 1

        #{header.join("\n")}
        The basket did not arrive.
      TEXT
      body = Support::ReplyBody.extract(
        text_body: text,
        stripped: "Salut Jane,")

      assert_includes body, "> quote 1"
      assert_includes body, "answer 1"
      assert_not_includes body, "did not arrive", header.first
      assert_not_includes body, header[1], header.first
      assert_includes Support::ReplyBody.original(text), "The basket did not arrive."
    end
  end

  test "keeps an inline quote ahead of an apple mail name stamp" do
    body = Support::ReplyBody.extract(
      text_body: inline_reply("Alex, 13 Dec 26, 15:34:"),
      stripped: "Salut Jane,\n\nMerci pour ton retour !")

    assert_includes body, "answer 2"
    assert_includes body, "A paragraph."
    assert_not_includes body, "15:34"
    assert_not_includes body, "did not arrive"
  end

  test "drops a quoted signature from the trailing original" do
    body = Support::ReplyBody.original(inline_reply("On Monday, Alex <alex@example.org> wrote:"))

    assert_includes body, "The basket did not arrive."
    assert_not_includes body, "--"
    assert_not_includes body, "Jane Doe"
    assert_not_includes body, "Example Farm"
    assert_not_includes body, "+00 00 000 00 00"
    assert_not_includes body, "www.example.org"
  end

  test "drops a nested quoted signature and an em dash signature" do
    source = inline_reply("On Monday, Alex <alex@example.org> wrote:")
    nested = source.gsub("> ", "> > ")
    em = source.sub("> -- ", "> —")
    en = source.sub("> -- ", "> –")

    [ nested, em, en ].each do |text|
      body = Support::ReplyBody.original(text)

      assert_includes body, "The basket did not arrive."
      assert_not_includes body, "Example Farm"
      assert_not_includes body, "www.example.org"
    end
  end

  test "keeps a quoted dash line when the author continues after it" do
    text = <<~TEXT.sub("DELIMITER", "> -- ")
      Here is the answer

      On Monday, Alex <alex@example.org> wrote:
      > The range is below.
      >
      DELIMITER
      > This is still the message, with a comma, so it stays.
      >
      > Please check the depot.
    TEXT

    body = Support::ReplyBody.original(text)

    assert_includes body, "The range is below."
    assert_includes body, "still the message"
    assert_includes body, "Please check the depot."
  end

  test "drops a multi-hop trailing original at its outermost header" do
    text = <<~TEXT
      Salut Jane,

      > quote 1
      answer 1

      ________________________________
      From: Alex <alex@example.org>
      Sent: Tuesday
      Subject: Re: Help

      Thanks for checking!

      On Monday, Jane <jane@example.org> wrote:
      > The basket did not arrive.
    TEXT

    body = Support::ReplyBody.extract(text_body: text, stripped: "Salut Jane,")

    assert_includes body, "> quote 1"
    assert_includes body, "answer 1"
    assert_not_includes body, "____"
    assert_not_includes body, "Thanks for checking"
    assert_not_includes body, "did not arrive"
  end

  test "does not treat a signature after a quoted original as an inline continuation" do
    text = <<~TEXT.sub("DELIMITER", "-- ")
      Salut Jane,

      On Monday, Alex <alex@example.org> wrote:
      > The basket did not arrive.

      DELIMITER
      Jane Doe
      Example Farm
      +00 00 000 00 00
      www.example.org
    TEXT

    body = Support::ReplyBody.extract(text_body: text, stripped: "Salut Jane,")

    assert_equal "Salut Jane,", body
  end

  test "does not cut prose starting with a colon label when no mail header follows" do
    text = <<~TEXT
      Salut Jane,

      > quote 1
      answer 1

      De : Genève
      We sent the basket on that date.
    TEXT

    body = Support::ReplyBody.extract(text_body: text, stripped: "Salut Jane,")

    assert_includes body, "De : Genève"
    assert_includes body, "We sent the basket on that date."
  end

  test "does not wipe a message that consists only of a dash signature" do
    text = <<~TEXT
      —
      Jane Doe
      Example Farm
      +00 00 000 00 00
      www.example.org
    TEXT

    assert_includes Support::MailSignature.strip_text(text), "Jane Doe"
  end

  test "strips a trailing operator signature" do
    with_env("ULTRA_ADMIN_NAME" => "Thibaud") do
      body = Support::ReplyBody.extract(
        text_body: "Voici\n\n++\nThibaud\n\nLe lundi, Jane a écrit :\nquoted",
        stripped: nil)

      assert_equal "Voici", body
    end
  end

  private

  def inline_reply(attribution)
    <<~TEXT.sub("DELIMITER", "> -- ")
      Salut Jane,

      Merci pour ton retour !

      > quote 1
      answer 1

      > quote 2
      answer 2

      A paragraph.

      closing

      #{attribution}
      > The basket did not arrive.
      >
      DELIMITER
      > Jane Doe
      > Example Farm
      > +00 00 000 00 00
      > www.example.org
    TEXT
  end
end
