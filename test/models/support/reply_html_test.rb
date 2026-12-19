# frozen_string_literal: true

require "test_helper"

class Support::ReplyHtmlTest < ActiveSupport::TestCase
  test "keeps apple mail quotes that are part of the reply" do
    html = <<~HTML
      <html><body>
        <div>Salut David,</div>
        <div><blockquote type="cite"><div>Question about the invoice?</div></blockquote></div>
        <div>The invoice was rebuilt.</div>
        <blockquote type="cite"><div>Could we force the annual number?</div></blockquote>
        <div>A checkbox would do that.</div>
        <div>++</div>
        <div>Thibaud</div>
        <div><br><blockquote type="cite"><div>On 9 Oct 2026, at 08:17, CSA Admin wrote:</div><div>Old thread</div></blockquote></div>
      </body></html>
    HTML

    with_env("ULTRA_ADMIN_NAME" => "Thibaud") do
      extracted = Support::ReplyHtml.extract(html)
      reply, original = Support::ReplyHtml.split_cited(html)

      assert_includes extracted, "Question about the invoice"
      assert_includes extracted, "Could we force"
      assert_includes extracted, "checkbox"
      assert_not_includes extracted, "Old thread"
      assert_not_includes extracted, "Thibaud"
      assert_includes reply, "Question about the invoice"
      assert_includes reply, "Could we force"
      assert_not_includes reply, "Old thread"
      assert_includes original, "Old thread"
      assert_not_includes original, "Question about the invoice"
    end
  end

  test "collapses doubled breaks and drops spacers against a quote" do
    html = <<~HTML
      <html><body>
        <div>Salut,</div>
        <div><br></div>
        <div><br></div>
        <div><blockquote type="cite"><div>Question one?</div></blockquote></div>
        <div><br></div>
        <div>Answer one.</div>
        <div><br></div>
        <div>Answer two.</div>
        <div><br></div>
        <div><br></div>
        <blockquote type="cite"><div>Question two?</div></blockquote>
        <div><br></div>
        <div>Closing.</div>
      </body></html>
    HTML

    extracted = Support::ReplyHtml.extract(html)
    root = Nokogiri::HTML::DocumentFragment.parse(extracted)
    spacers = root.css("div").select { |node| node.inner_html == "<br>" }

    assert_includes extracted, "Question one"
    assert_includes extracted, "Question two"
    assert_equal 1, spacers.size
    assert_equal "Answer one.", spacers.first.previous_element.text
    assert_equal "Answer two.", spacers.first.next_element.text
  end

  test "keeps an intent cite that sits just before the signature" do
    html = <<~HTML
      <html><body>
        <div>Answer.</div>
        <blockquote type="cite"><div>Last question?</div></blockquote>
        <div>++</div>
        <div>Thibaud</div>
      </body></html>
    HTML

    with_env("ULTRA_ADMIN_NAME" => "Thibaud") do
      extracted = Support::ReplyHtml.extract(html)
      reply, original = Support::ReplyHtml.split_cited(html)

      assert_includes extracted, "Last question"
      assert_not_includes extracted, "Thibaud"
      assert_includes reply, "Last question"
      assert_nil original
    end
  end

  test "keeps apple mail new content and drops cite blockquote" do
    html = <<~HTML
      <html><body>
        <div>Voici le lien</div>
        <blockquote type="cite"><div>quoted</div></blockquote>
      </body></html>
    HTML

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "Voici le lien"
    assert_not_includes extracted, "quoted"
  end

  test "cuts at the wrap marker" do
    html = <<~HTML
      <div>New answer</div>
      <p id="csa-admin-reply-above">marker</p>
      <div>old thread</div>
    HTML

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "New answer"
    assert_not_includes extracted, "old thread"
    assert_not_includes extracted, "csa-admin-reply-above"
  end

  test "drops a trailing untyped quote that repeats the thread" do
    html = <<~HTML
      <p>Mmm, étrange en effet.</p>
      <blockquote>
        <p>On 24 Jun 2026, at 21:16, Jane wrote:</p>
        <p>Facture n 1167</p>
      </blockquote>
    HTML

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "étrange"
    assert_not_includes extracted, "Facture n 1167"
  end

  test "cuts wrap-shaped payload at the table marker and drops the quoted previous" do
    html = <<~HTML
      <html><body>
        <p>My answer</p>
        <table id="csa-admin-reply-above"><tr><td>marker</td></tr></table>
        <blockquote type="cite">
          <p>Jane, 13 Sep:</p>
          <p>old thread</p>
        </blockquote>
      </body></html>
    HTML

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "My answer"
    assert_not_includes extracted, "old thread"
    assert_not_includes extracted, "csa-admin-reply-above"
    assert_not_includes extracted, "Jane, 13 Sep"
  end

  test "keeps a cited original when converting informal mail" do
    html = <<~HTML
      <html><body>
        <p>Here is the answer</p>
        <blockquote type="cite"><div>Hello from the member</div></blockquote>
      </body></html>
    HTML

    extracted = Support::ReplyHtml.extract(html, keep_cited: true)

    assert_includes extracted, "Here is the answer"
    assert_includes extracted, "Hello from the member"
    assert_includes extracted, "blockquote"
  end

  test "split_cited returns the reply and original as two fragments" do
    html = <<~HTML
      <html><body>
        <p>Here is the answer</p>
        <blockquote type="cite">
          <p>On Mon, Jane Doe wrote:</p>
          <p>Hello from the member</p>
        </blockquote>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "Here is the answer"
    assert_not_includes reply, "Hello from the member"
    assert_includes original, "Hello from the member"
    assert_not_includes original, "On Mon"
    assert_not_includes original, "Here is the answer"
  end

  test "split_cited unwraps an apple mail cite nested under the signature" do
    html = <<~HTML
      <div>Salut Sam,</div>
      <div>The import is ready.</div>
      <div>++<br>Thibaud<br id="lineBreakAtBeginningOfMessage"><div>
        <br><blockquote type="cite">
          <div>On 29 Oct 2026, at 17:21, Sam &lt;sam@example.test&gt; wrote:</div>
          <br class="Apple-interchange-newline">
          <div><span>Salut</span><div>Could you import this file?</div><div>Sam</div></div>
        </blockquote>
      </div><br></div>
    HTML

    with_env("ULTRA_ADMIN_NAME" => "Thibaud") do
      reply, original = Support::ReplyHtml.split_cited(html)
      shown = Support::ReplyHtml.present(original)

      assert_includes reply, "import is ready"
      assert_not_includes reply, "this file"
      assert_not_includes reply, "wrote"
      assert_includes original, "this file"
      assert_not_includes original, "blockquote"
      assert_not_includes original, "wrote"
      assert_not_includes shown, "blockquote"
      assert_includes shown, "this file"
    end
  end

  test "present unwraps a stored cite that is the whole message" do
    html = <<~HTML
      <br id="lineBreakAtBeginningOfMessage"><div>
        <br><blockquote type="cite">
          <div>On 29 Oct 2026, at 17:21, Sam wrote:</div>
          <div>Could you import this file?</div>
        </blockquote>
      </div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "this file"
    assert_not_includes shown, "blockquote"
    assert_not_includes shown, "wrote"
  end

  test "split_cited treats a thunderbird cite prefix as the original header" do
    html = <<~HTML
      <html><body>
        <p>Here is the answer</p>
        <div class="moz-cite-prefix">On Monday, Jane Doe wrote:<br></div>
        <blockquote type="cite">
          <p>Hello from the member</p>
        </blockquote>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "Here is the answer"
    assert_not_includes reply, "Hello from the member"
    assert_not_includes reply, "On Monday"
    assert_includes original, "Hello from the member"
    assert_not_includes original, "On Monday"
  end

  test "split_cited skips a header-only cite and keeps the following original" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <div>
          <blockquote type="cite">On 13 Oct 2026, at 06:19, Jane Doe wrote:<br><br></blockquote>
        </div>
        <blockquote type="cite">
          <div>Hello from the member</div>
          <div><img alt="image.png" src="cid:shot@mail"></div>
          <div>---</div>
          <div>Jane Doe</div>
        </blockquote>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "Here is the answer"
    assert_not_includes reply, "Hello from the member"
    assert_not_includes reply, "On 13 Oct"
    assert_includes original, "Hello from the member"
    assert_includes original, "image.png"
    assert_not_includes original, "On 13 Oct"
    assert_not_includes original, "Here is the answer"
  end

  test "drops a proton mail quote block" do
    html = <<~HTML
      <div>Yes super ! Merci :)</div>
      <div>Au plaisir !</div>
      <div class="protonmail_quote">
        -------- Original Message --------<br>
        On Tuesday, 09/22/26 at 13:12 CSA Admin &lt;ticket@support.csa-admin.org&gt; wrote:
      </div>
    HTML

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "Yes super"
    assert_includes extracted, "Au plaisir"
    assert_not_includes extracted, "Original Message"
    assert_not_includes extracted, "wrote"
  end

  test "present drops a stored proton quote and a leftover separator" do
    html = <<~HTML
      <div>Yes super ! Merci :)</div>
      <br>
      <div class="protonmail_quote">-------- Original Message --------</div>
      <p>——– Original Message ——–</p>
    HTML

    presented = Support::ReplyHtml.present(html)

    assert_includes presented, "Yes super"
    assert_not_includes presented, "Original Message"
    assert_not_includes presented, "protonmail_quote"
    assert_not_includes presented, "<br"
  end

  test "present drops a proton sent-from line and an indented sign-off" do
    signoff = Support::ReplyHtml.present(<<~HTML)
      <div class="rich-text">
        <p>Oui bien sûr !</p>
        <pre><code>    Arthur Pasquier
</code></pre>
      </div>
    HTML
    sent = Support::ReplyHtml.present(<<~HTML)
      <div class="rich-text">
        <p>Pour lui c’est une habitude.</p>
        <p>Arthur</p>
        <p>Sent from <a href="https://proton.me/mail/home">Proton Mail</a> for Android.</p>
        <p>——– Original Message ——–</p>
      </div>
    HTML

    assert_includes signoff, "Oui bien sûr"
    assert_not_includes signoff, "Pasquier"
    assert_not_includes signoff, "<pre"
    assert_includes sent, "habitude"
    assert_includes sent, "Arthur"
    assert_not_includes sent, "Proton Mail"
    assert_not_includes sent, "Original Message"
  end

  test "drops inbound font styles but keeps the reply" do
    html = <<~HTML
      <html><body>
        <div style="font-family: Arial, sans-serif; font-size: 14px;">top - merci beaucoup !</div>
        <blockquote type="cite"><div>quoted</div></blockquote>
      </body></html>
    HTML

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "merci beaucoup"
    assert_not_includes extracted, "font-size"
    assert_not_includes extracted, "font-family"
    assert_not_includes extracted, "style="
    assert_not_includes extracted, "quoted"
  end

  test "present drops a stored client font size" do
    html = %(<div style="font-family: Arial, sans-serif; font-size: 14px;">top - merci beaucoup ! manuel</div>)

    presented = Support::ReplyHtml.present(html)

    assert_includes presented, "merci beaucoup"
    assert_not_includes presented, "font-size"
    assert_not_includes presented, "style="
  end

  test "display collapses doubled breaks and spacers around a kept quote" do
    html = <<~HTML
      <div>Answer.</div>
      <div><br></div>
      <div></div>
      <div><br></div>
      <blockquote type="cite"><div>Quoted question?</div></blockquote>
      <br>
      <div>Next.</div>
      <div><br></div>
      <div><br></div>
      <div>After.</div>
    HTML

    [ Support::ReplyHtml.strip_styles(html), Support::ReplyHtml.present(html) ].each do |shown|
      root = Nokogiri::HTML::DocumentFragment.parse(shown)
      spacers = root.element_children.select { |node|
        node.name == "br" || node.inner_html == "<br>" || node.inner_html.blank?
      }

      assert_includes shown, "Quoted question"
      assert_equal 1, spacers.size
      assert_equal "Next.", spacers.first.previous_element.text
      assert_equal "After.", spacers.first.next_element.text
    end
  end

  test "drops apple mail spacer paragraphs between margin blocks and before wrapped quotes" do
    body = <<~HTML
      <p style="margin: 0px;"><span>Hello,</span></p>
      <p style="margin: 0px;"><span>&nbsp;</span></p>
      <p style="margin: 0px;"><span>Thanks for the update.</span></p>
      <p style="margin: 0px;"><span>&nbsp;</span></p>
      <div><span>
        <blockquote type="cite"><div>Quoted question?</div></blockquote>
        <p style="margin: 0px;"><span>Yes, both are possible:</span></p>
        <p style="margin: 0px;"><span>&nbsp;</span></p>
        <ul><li>First option</li><li>Second option</li></ul>
      </span></div>
    HTML
    html = <<~HTML
      <html><body>
        #{body}
        <blockquote type="cite">
          <div>On Monday, Sam wrote:</div>
          <div>Old thread</div>
        </blockquote>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)
    extracted = Support::ReplyHtml.extract(html)
    stripped = Support::ReplyHtml.strip_styles(body)
    presented = Support::ReplyHtml.present(body)

    [ reply, extracted, stripped, presented ].each do |result|
      root = Nokogiri::HTML::DocumentFragment.parse(result)

      assert_includes result, "Hello,"
      assert_includes result, "Thanks for the update."
      assert_includes result, "Quoted question?"
      assert_includes result, "Yes, both are possible:"
      assert_includes result, "First option"
      assert_not_includes result, "Old thread"
      assert_equal [ "Hello,", "Thanks for the update.", "Yes, both are possible:" ],
        root.css("p").map { |node| node.text.strip }
    end

    assert_includes original, "Old thread"
  end

  test "keeps a stored paragraph break and folds a longer run" do
    html = <<~HTML
      <div>Hello.<br><br>Thanks.<br>Sam</div>
      <div><br></div>
      <br><br>
      <div>Next.</div>
      <div>Run.<br><br><br><br>After.</div>
    HTML

    shown = Support::ReplyHtml.present(html)
    root = Nokogiri::HTML::DocumentFragment.parse(shown)
    hello = root.at("div")

    assert_equal %w[br br br], hello.element_children.map(&:name)
    assert_equal "Thanks.", hello.element_children[1].next.text.strip
    assert_equal "Sam", hello.element_children[2].next.text.strip
    assert_equal "<br>", root.element_children[1].inner_html
    assert_equal "Next.", root.element_children[2].text
    assert_equal 2, root.element_children.last.css("br").size
  end

  test "keeps styles inside a liquid code fence" do
    html = %(<pre style="white-space: pre"><code>{% if member.salary_basket %}</code></pre>)

    extracted = Support::ReplyHtml.extract(html)

    assert_includes extracted, "white-space"
    assert_includes extracted, "salary_basket"
  end

  test "drops a gmail signature and the dash delimiter" do
    html = <<~HTML
      <div dir="ltr">Nothing urgent.</div>
      <div>warm regards,&nbsp;</div>
      <div>Sam</div>
      <br><div><br clear="all"></div>
      <span class="gmail_signature_prefix">-- </span><br>
      <div dir="ltr" class="gmail_signature" data-smartmail="gmail_signature">
        <div><b>Green Farm</b></div>
        <div><a href="https://example.test">Website</a> | Newsletter</div>
      </div>
    HTML

    presented = Support::ReplyHtml.present(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes presented, "warm regards"
    assert_includes presented, "Sam"
    assert_not_includes presented, "Green Farm"
    assert_not_includes presented, "Website"
    assert_not_includes presented, "--"
    assert_not_includes extracted, "Green Farm"
    assert_includes extracted, "Nothing urgent"
  end

  test "drops a gmail signature that has no dash delimiter" do
    html = <<~HTML
      <div dir="auto">have a good evening!</div>
      <div dir="auto">Sam</div>
      <div><br clear="all"><div>
        <div dir="ltr" class="gmail_signature" data-smartmail="gmail_signature">
          <div><b>Green Farm</b></div>
          <div>Nico Street 20</div>
        </div>
      </div></div>
    HTML

    quote = '<div class="gmail_quote">On Wed, Sam wrote:<blockquote>Earlier</blockquote></div>'
    presented = Support::ReplyHtml.present(html)
    reply, original = Support::ReplyHtml.split_cited(html + quote)

    assert_includes presented, "good evening"
    assert_includes presented, "Sam"
    assert_not_includes presented, "Green Farm"
    assert_not_includes presented, "Nico Street"
    assert_includes reply, "good evening"
    assert_not_includes reply, "Green Farm"
    assert_not_includes reply, "Earlier"
    assert_includes original, "Earlier"
  end

  test "drops an infomaniak image signature and its address block" do
    html = <<~HTML
      <div>Thanks for the help.</div>
      <div>Sam</div>
      <div data-ik-opengraph-ignore="">
        <p><b>Green Farm</b> nearby produce</p>
        <div><b>1 Farm Road<br>000.000.00.00<br><a href="https://example.test">example.test</a></b></div>
        <div><img src="https://workspace.storage.infomaniak.com/signature/logo" alt="sign">&nbsp;</div>
      </div>
    HTML
    rendered = html.gsub(/ data-ik-opengraph-ignore=""/, "")

    [ html, rendered ].each do |source|
      shown = Support::ReplyHtml.present(source)

      assert_includes shown, "Thanks for the help"
      assert_includes shown, "Sam"
      assert_not_includes shown, "Green Farm"
      assert_not_includes shown, "Farm Road"
      assert_not_includes shown, "infomaniak"
    end
  end

  test "drops a thunderbird signature image" do
    html = <<~HTML
      <div>Thanks for the update.</div>
      <div class="moz-signature"><img src="cid:sign@example.test" border="0"></div>
    HTML

    shown = Support::ReplyHtml.present(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes shown, "Thanks for the update"
    assert_not_includes shown, "moz-signature"
    assert_not_includes shown, "cid:"
    assert_not_includes extracted, "cid:"
  end

  test "does not keep a signature image as a file part" do
    html = <<~HTML
      <div>See this.</div>
      <img src="cid:shot@example.test">
      <div class="moz-signature"><img src="cid:sign@example.test"></div>
    HTML
    parts = [
      { "ContentID" => "<sign@example.test>", "Name" => "logo.jpeg" },
      { "ContentID" => "shot@example.test", "Name" => "shot.png" },
      { "Name" => "notes.pdf" }
    ]

    kept = Support::MailSignature.without_signature_parts(parts, html)

    assert_equal %w[shot.png notes.pdf], kept.map { |part| part["Name"] }
  end

  test "drops a gmail signature after an inline dash delimiter" do
    html = <<~HTML
      <div>Thanks for the update.</div>
      <div>Merci<br><br>On Monday, CSA Admin wrote:
        <blockquote class="gmail_quote"><div>Earlier</div></blockquote>
      </div>
      <br><br>-- <br><div dir="ltr"><div>
        <div><img src="https://ci3.googleusercontent.com/mail-sig/logo" width="96" height="76"></div>
        <div><i>Green Farm</i></div>
        <div>1 Farm Road</div>
      </div></div>
    HTML

    shown = Support::ReplyHtml.present(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes shown, "Thanks for the update"
    assert_includes shown, "Merci"
    assert_not_includes shown, "Green Farm"
    assert_not_includes shown, "Farm Road"
    assert_not_includes shown, "mail-sig"
    assert_not_includes shown, "--"
    assert_not_includes extracted, "Green Farm"
    assert_includes extracted, "Thanks for the update"
  end

  test "keeps a bare dash that is not the signature delimiter" do
    html = <<~HTML
      <div>Range is 1 -- 3.</div>
      <div>--<br>not a signature</div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "1 -- 3"
    assert_includes shown, "not a signature"
  end

  test "keeps only the emoji from an infomaniak reaction" do
    html = <<~HTML
      <div><div>
        <table bgcolor="#F4F6FD">
          <tr><td>
            <span>👍</span><span> </span><span>Sam</span> a réagi à l’e-mail
          </td></tr>
        </table>
        <div>Réaction envoyée avec <a href="https://www.infomaniak.com/gtl/apps.kmail">Infomaniak Mail</a></div>
      </div></div>
    HTML

    shown = Support::ReplyHtml.present(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes shown, "👍"
    assert_not_includes shown, "Sam"
    assert_not_includes shown, "Infomaniak"
    assert_not_includes shown, "<table"
    assert_equal shown, extracted
  end

  test "drops a french contact card after the sign-off on a quoted original" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <blockquote type="cite">
          <div>On Monday, Jane Doe &lt;jane@example.test&gt; wrote:</div>
          <div>Bonjour,</div>
          <div><br></div>
          <div>Le panier de mardi n'est pas arrivé au point de dépôt.</div>
          <div><br></div>
          <div>Cordialement,</div>
          <div><br></div>
          <div><b>Camille Martin</b></div>
          <div>Responsable</div>
          <div><a href="https://example.test">example.test</a></div>
          <div>+33 1 23 45 67 89</div>
          <div><a href="mailto:camille@example.test">camille@example.test</a></div>
        </blockquote>
      </body></html>
    HTML

    _reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes original, "Le panier de mardi"
    assert_includes original, "Cordialement"
    assert_not_includes original, "Camille Martin"
    assert_not_includes original, "Responsable"
    assert_not_includes original, "example.test"
    assert_not_includes original, "23 45 67"
    assert_not_includes original, "camille@example.test"
  end

  test "drops a contact card packed into one block after the sign-off" do
    html = <<~HTML
      <div>Bonjour,</div>
      <div>Le panier de mardi n'est pas arrivé.</div>
      <div>Cordialement,<br><b>Camille Martin</b><br>Responsable<br>
        <a href="https://example.test">example.test</a><br>
        12 rue des Lilas<br>1200 Genève<br>
        +33 1 23 45 67 89<br>
        <a href="mailto:camille@example.test">camille@example.test</a>
      </div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "Le panier de mardi"
    assert_includes shown, "Cordialement"
    assert_not_includes shown, "Camille Martin"
    assert_not_includes shown, "rue des Lilas"
    assert_not_includes shown, "Genève"
    assert_not_includes shown, "camille@example.test"
  end

  test "drops a contact card stored in a trailing table" do
    html = <<~HTML
      <div>Bonjour,</div>
      <div>Le panier de mardi n'est pas arrivé au point de dépôt.</div>
      <div>Cordialement,</div>
      <table>
        <tr><td>
          <b>Camille Martin</b><br>Responsable<br>
          <a href="https://example.test">example.test</a><br>
          +33 1 23 45 67 89<br>
          <a href="mailto:camille@example.test">camille@example.test</a>
        </td></tr>
      </table>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "Le panier de mardi"
    assert_includes shown, "Cordialement"
    assert_not_includes shown, "Camille Martin"
    assert_not_includes shown, "<table"
    assert_not_includes shown, "camille@example.test"
  end

  test "drops a nested card after merci pour ton aide" do
    html = <<~HTML
      <div>
        <div>Bonjour,</div>
        <div>Le panier de mardi n'est pas arrivé au point de dépôt.</div>
        <div>Peux-tu vérifier le planning de la tournée?</div>
        <div>Merci pour ton aide,</div>
        <div>
          <div><b>Camille Martin</b></div>
          <div>Coordinatrice ACP2 <a href="https://example.test" class="ik-text-editor__link">example.test</a></div>
          <div>+33 1 23 45 67 89 - camille@example.test</div>
        </div>
      </div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "Le panier de mardi"
    assert_includes shown, "planning de la tournée"
    assert_includes shown, "Merci pour ton aide"
    assert_not_includes shown, "Camille Martin"
    assert_not_includes shown, "ACP2"
    assert_not_includes shown, "example.test"
    assert_not_includes shown, "23 45 67"
    assert_not_includes shown, "camille@example.test"
  end

  test "drops a contact card after merci pour votre aide" do
    html = <<~HTML
      <div>Le panier manque.</div>
      <div>Merci pour votre aide,</div>
      <div><b>Camille Martin</b></div>
      <div>Responsable</div>
      <div><a href="https://example.test">example.test</a></div>
      <div>+33 1 23 45 67 89</div>
      <div>camille@example.test</div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "Le panier manque"
    assert_includes shown, "Merci pour votre aide"
    assert_not_includes shown, "Camille Martin"
    assert_not_includes shown, "example.test"
    assert_not_includes shown, "camille@example.test"
  end

  test "keeps a request that mentions a phone and an email after the sign-off" do
    html = <<~HTML
      <div>Le panier manque.</div>
      <div>Cordialement,</div>
      <div>Pouvez-vous m'écrire à camille@example.test ou m'appeler au 01 23 45 67 89 demain matin?</div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "Cordialement"
    assert_includes shown, "camille@example.test"
    assert_includes shown, "01 23 45 67 89"
    assert_includes shown, "demain matin"
  end

  test "keeps prose that follows a sign-off" do
    html = <<~HTML
      <div>Le panier manque.</div>
      <div>Cordialement, pouvez-vous regarder la livraison?</div>
      <div>Cordialement,</div>
      <div>Je serai absent la semaine prochaine et je voulais le signaler avant la livraison.</div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "pouvez-vous regarder"
    assert_includes shown, "absent la semaine prochaine"
  end

  test "keeps a phone number that is part of the message" do
    html = <<~HTML
      <div>Pouvez-vous m'appeler au 01 23 45 67 89 demain matin?</div>
      <div>Le panier manque.</div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "01 23 45 67 89"
    assert_includes shown, "Le panier manque"
  end

  test "keeps a reply image that is not a signature" do
    html = <<~HTML
      <div>See the invoice.</div>
      <div><img src="https://admin.example.test/rails/active_storage/blobs/shot.png" alt="shot"></div>
    HTML

    shown = Support::ReplyHtml.present(html)

    assert_includes shown, "shot.png"
    assert_includes shown, "invoice"
  end

  test "keeps apple mail inline quotes when the author answers after them" do
    html = <<~HTML
      <html><body>
        <div>Salut Jane,</div>
        <div>Merci pour ton retour !</div>
        <blockquote type="cite"><div>quote 1</div></blockquote>
        <div>answer 1</div>
        <blockquote type="cite"><div>quote 2</div></blockquote>
        <div>answer 2</div>
        <div>A paragraph.</div>
        <div>closing</div>
        <blockquote type="cite">
          <div>Alex, 13 Dec 26, 15:34:</div>
          <div>The basket did not arrive.</div>
        </blockquote>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes reply, "answer 1"
    assert_includes reply, "quote 2"
    assert_includes reply, "A paragraph."
    assert_not_includes reply, "did not arrive"
    assert_includes extracted, "answer 2"
    assert_not_includes extracted, "did not arrive"
    assert_includes original, "did not arrive"
    assert_not_includes original, "answer 1"
  end

  test "keeps gmail inline quotes when the author answers after them" do
    html = <<~HTML
      <html><body>
        <div dir="ltr">Salut Jane,</div>
        <div dir="ltr">Merci pour ton retour !</div>
        <blockquote class="gmail_quote"><div>quote 1</div></blockquote>
        <div dir="ltr">answer 1</div>
        <blockquote class="gmail_quote"><div>quote 2</div></blockquote>
        <div dir="ltr">answer 2</div>
        <div class="gmail_quote">
          <div class="gmail_attr">On Monday, Alex &lt;alex@example.org&gt; wrote:<br></div>
          <blockquote class="gmail_quote"><div>The basket did not arrive.</div></blockquote>
        </div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "quote 1"
    assert_includes reply, "answer 1"
    assert_includes reply, "answer 2"
    assert_not_includes reply, "did not arrive"
    assert_not_includes reply, "wrote"
    assert_includes original, "did not arrive"
    assert_not_includes original, "answer 1"
  end

  test "keeps gmail inline quotes wrapped in one gmail_quote container" do
    html = <<~HTML
      <html><body>
        <div dir="ltr">Salut Jane,</div>
        <div dir="ltr">Merci pour ton retour !</div>
        <div class="gmail_quote">
          <blockquote class="gmail_quote"><div>quote 1</div></blockquote>
          <div dir="ltr">answer 1</div>
          <blockquote class="gmail_quote"><div>quote 2</div></blockquote>
          <div dir="ltr">answer 2</div>
          <div dir="ltr">A paragraph.</div>
          <div class="gmail_attr">On Monday, Alex &lt;alex@example.org&gt; wrote:<br></div>
          <blockquote class="gmail_quote"><div>The basket did not arrive.</div></blockquote>
        </div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "answer 1"
    assert_includes reply, "quote 2"
    assert_includes reply, "A paragraph."
    assert_not_includes reply, "did not arrive"
    assert_not_includes reply, "wrote"
    assert_includes original, "did not arrive"
    assert_not_includes original, "answer 2"
  end

  test "keeps an outlook inline quote ahead of divRplyFwdMsg" do
    html = <<~HTML
      <html><body>
        <div>Salut Jane,</div>
        <div>Merci pour ton retour !</div>
        <blockquote><div>quote 1</div></blockquote>
        <div>answer 1</div>
        <div>A paragraph.</div>
        <div id="divRplyFwdMsg">
          <b>From:</b> Alex &lt;alex@example.org&gt;<br>
          <b>Sent:</b> Monday<br>
          <b>Subject:</b> Help
        </div>
        <div>The basket did not arrive.</div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "quote 1"
    assert_includes reply, "answer 1"
    assert_includes reply, "A paragraph."
    assert_not_includes reply, "did not arrive"
    assert_not_includes reply, "divRplyFwdMsg"
    assert_includes original, "did not arrive"
    assert_not_includes original, "answer 1"
  end

  test "keeps gmail inline quotes when gmail_attr sits above them in one container" do
    html = <<~HTML
      <html><body>
        <div dir="ltr">Salut Jane,</div>
        <div class="gmail_quote">
          <div dir="ltr" class="gmail_attr">On Monday, Alex &lt;alex@example.org&gt; wrote:<br></div>
          <blockquote class="gmail_quote"><div>quote 1</div></blockquote>
          <div dir="ltr">answer 1</div>
          <blockquote class="gmail_quote"><div>quote 2</div></blockquote>
          <div dir="ltr">answer 2</div>
          <blockquote class="gmail_quote"><div>The basket did not arrive.</div></blockquote>
        </div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes reply, "answer 1"
    assert_includes reply, "answer 2"
    assert_not_includes reply, "did not arrive"
    assert_includes original, "did not arrive"
    assert_includes extracted, "answer 1"
    assert_includes extracted, "answer 2"
    assert_not_includes extracted, "did not arrive"
  end

  test "extracts an apple mail stamped original even when a signature trails it" do
    html = <<~HTML
      <html><body>
        <div>Salut Jane,</div>
        <blockquote type="cite"><div>quote 1</div></blockquote>
        <div>answer 1</div>
        <blockquote type="cite">
          <div>Alex, 13 Dec 26, 15:34:</div>
          <div>The basket did not arrive.</div>
        </blockquote>
        <div class="gmail_signature">Jane Doe</div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "quote 1"
    assert_includes reply, "answer 1"
    assert_not_includes reply, "did not arrive"
    assert_not_includes reply, "Jane Doe"
    assert_includes original, "did not arrive"
  end

  test "strips a trailing operator signature" do
    html = <<~HTML
      <html><body>
        <p>Voici le lien</p>
        <p>++</p>
        <p>Thibaud</p>
        <blockquote type="cite"><div>quoted</div></blockquote>
      </body></html>
    HTML

    with_env("ULTRA_ADMIN_NAME" => "Thibaud") do
      extracted = Support::ReplyHtml.extract(html)

      assert_includes extracted, "Voici le lien"
      assert_not_includes extracted, "++"
      assert_not_includes extracted, "Thibaud"
      assert_not_includes extracted, "quoted"
    end
  end

  test "flattens sibling cite paragraphs and keeps inline quotes in the reply" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <blockquote type="cite"><div>Quoted question?</div></blockquote>
        <div>Yes, that works.</div>
        <div>On 13 Oct 2026, at 06:19, Jane Doe &lt;jane@example.test&gt; wrote:</div>
        <div>
          <blockquote type="cite">Coucou</blockquote>
          <blockquote type="cite"><br></blockquote>
          <blockquote type="cite">Avant tout merci pour le suivi.</blockquote>
          <blockquote type="cite"><br></blockquote>
          <blockquote type="cite">En gros le panier est bien arrivé.</blockquote>
          <blockquote type="cite"><br></blockquote>
          <blockquote type="cite">See the earlier note<blockquote type="cite"><div>The basket did not arrive.</div></blockquote></blockquote>
        </div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)
    shown = Support::ReplyHtml.present(original)
    reply_shown = Support::ReplyHtml.present(reply)
    root = Nokogiri::HTML::DocumentFragment.parse(shown)
    plain = ActionText::Content.new(shown).to_plain_text

    assert_includes reply, "Here is the answer"
    assert_includes reply, "Quoted question?"
    assert_includes reply, "Yes, that works."
    assert_includes reply, "blockquote"
    assert_not_includes reply, "panier"
    assert_includes reply_shown, "blockquote"
    assert_includes reply_shown, "Quoted question?"
    assert_not_includes original, "wrote"
    assert_not_includes original, "Here is the answer"
    assert_not_includes original, "Quoted question"
    assert_includes shown, "did not arrive"
    assert_equal 1, root.css("blockquote").size
    assert_includes root.at("blockquote").text, "did not arrive"
    assert_equal "div", root.at("blockquote").parent.name
    assert_equal [
      "Coucou",
      "Avant tout merci pour le suivi.",
      "En gros le panier est bien arrivé."
    ], root.css("p").map { |node| node.text.strip }
    assert_match(/Coucou\n\nAvant tout merci pour le suivi\./, plain)
    assert_match(/bien arrivé\.\n\nSee the earlier note/, plain)
  end

  test "present flattens a stored run of sibling cites" do
    html = <<~HTML
      <div>
        <blockquote type="cite">Coucou</blockquote>
        <blockquote type="cite"><br></blockquote>
        <blockquote>Second paragraph.</blockquote>
        <blockquote class="gmail_quote"><br></blockquote>
        <blockquote class="gmail_quote">Third paragraph.</blockquote>
      </div>
    HTML

    shown = Support::ReplyHtml.present(html)
    root = Nokogiri::HTML::DocumentFragment.parse(shown)

    assert_not_includes shown, "blockquote"
    assert_not_includes shown, "gmail_quote"
    assert_equal [ "Coucou", "Second paragraph.", "Third paragraph." ],
      root.css("p").map { |node| node.text.strip }
  end

  test "keeps a nested quote inside a single outer cite" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <blockquote type="cite">
          <div>On 29 Oct 2026, at 17:21, Sam &lt;sam@example.test&gt; wrote:</div>
          <div>Could you import this file?</div>
          <blockquote type="cite"><div>The basket did not arrive.</div></blockquote>
        </blockquote>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)
    shown = Support::ReplyHtml.present(original)

    assert_includes reply, "Here is the answer"
    assert_not_includes reply, "this file"
    assert_not_includes reply, "blockquote"
    assert_includes original, "this file"
    assert_includes original, "did not arrive"
    assert_includes original, "blockquote"
    assert_not_includes original, "wrote"
    assert_equal original, shown
  end

  test "flattens gmail sibling cites and nested wrapper divs" do
    gmail = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <div class="gmail_quote gmail_quote_container">
          <div dir="ltr" class="gmail_attr">On Tue, Oct 13, 2026 at 6:19 AM Jane Doe &lt;jane@example.test&gt; wrote:<br></div>
          <blockquote class="gmail_quote">First paragraph.</blockquote>
          <blockquote class="gmail_quote"><br></blockquote>
          <blockquote class="gmail_quote">Second paragraph.</blockquote>
        </div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(gmail)
    root = Nokogiri::HTML::DocumentFragment.parse(original)

    assert_includes reply, "Here is the answer"
    assert_not_includes reply, "First paragraph"
    assert_not_includes original, "blockquote"
    assert_not_includes original, "gmail_quote"
    assert_not_includes original, "wrote"
    assert_equal [ "First paragraph.", "Second paragraph." ],
      root.css("p").map { |node| node.text.strip }

    nested = <<~HTML
      <div>
        <div>
          <blockquote type="cite">First paragraph.</blockquote>
          <blockquote type="cite"><br></blockquote>
          <blockquote type="cite">Second paragraph.</blockquote>
        </div>
      </div>
    HTML

    shown = Support::ReplyHtml.present(nested)
    nested_root = Nokogiri::HTML::DocumentFragment.parse(shown)

    assert_not_includes shown, "blockquote"
    assert_equal [ "First paragraph.", "Second paragraph." ],
      nested_root.css("p").map { |node| node.text.strip }
  end

  test "keeps mixed text and sibling blockquotes untouched" do
    html = <<~HTML
      <div>Intro line</div>
      <blockquote>First quote</blockquote>
      <blockquote>Second quote</blockquote>
    HTML

    [ Support::ReplyHtml.present(html), Support::ReplyHtml.strip_styles(html) ].each do |shown|
      root = Nokogiri::HTML::DocumentFragment.parse(shown)

      assert_includes shown, "Intro line"
      assert_equal [ "First quote", "Second quote" ],
        root.css("blockquote").map { |node| node.text.strip }
    end
  end

  test "extracts an apple mail trailing inline image after the closing quote wrapper" do
    html = <<~HTML
      <html><body>
        <div style="font-family:Helvetica;font-size:14px">
          <div>Hey Jane,</div>
          <div><br></div>
          <div>Thanks for the screenshot, it is fixed now.</div>
          <div><br></div>
          <div>On 19 Dec 2026, at 19:10, jane@example.test wrote:</div>
          <blockquote type="cite"><p>Dear Support,<br><br>Do you see why this failed?</p></blockquote>
        </div>
        <img alt="screenshot.png" src="cid:orig@mail" width="640">
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)
    extracted = Support::ReplyHtml.extract(html)

    assert_includes reply, "Thanks for the screenshot"
    assert_not_includes reply, "wrote:"
    assert_not_includes reply, "blockquote"
    assert_not_includes reply, "cid:orig@mail"
    assert_includes extracted, "Thanks for the screenshot"
    assert_not_includes extracted, "wrote:"
    assert_not_includes extracted, "cid:orig@mail"
    assert_includes original, "Do you see why this failed?"
    assert_includes original, "cid:orig@mail"
    assert_not_includes original, "blockquote"
    assert_not_includes original, "wrote:"
    assert_not_includes original, "Thanks for the screenshot"
  end

  test "extracts a trailing image wrapper after a cite while keeping reply images before it" do
    html = <<~HTML
      <html><body>
        <div>Here is my reply.</div>
        <div><img alt="reply.png" src="cid:reply@mail"></div>
        <div>On 19 Dec 2026, at 19:10, jane@example.test wrote:</div>
        <blockquote type="cite"><p>Original question.</p></blockquote>
        <div><br><img alt="orig.png" src="cid:orig@mail"></div>
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_includes reply, "Here is my reply."
    assert_includes reply, "cid:reply@mail"
    assert_not_includes reply, "cid:orig@mail"
    assert_not_includes reply, "Original question."
    assert_includes original, "Original question."
    assert_includes original, "cid:orig@mail"
    assert_not_includes original, "cid:reply@mail"
    assert_not_includes original, "blockquote"
  end

  test "keeps a trailing inline image when there is no trailing quote" do
    html = <<~HTML
      <html><body>
        <div>Hello</div>
        <blockquote type="cite"><div>Quoted question?</div></blockquote>
        <div>See this screenshot:</div>
        <img alt="reply.png" src="cid:reply@mail">
      </body></html>
    HTML

    reply, original = Support::ReplyHtml.split_cited(html)

    assert_nil original
    assert_includes reply, "Quoted question?"
    assert_includes reply, "See this screenshot:"
    assert_includes reply, "cid:reply@mail"
  end
end
