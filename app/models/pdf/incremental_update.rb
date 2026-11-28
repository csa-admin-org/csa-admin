# frozen_string_literal: true

require "digest"
require "strscan"
require "zlib"

module PDF
  class IncrementalUpdate
    class UnsupportedPDF < StandardError; end

    REF_RE = /\A(\d+)\s+(\d+)\s+R\z/

    def initialize(bytes)
      @bytes = bytes.b
      raise UnsupportedPDF, "Not a PDF document" unless @bytes.start_with?("%PDF-")

      @xref = {}
      @updates = {}
      parse_xref_chain
    end

    def add_object(body)
      num = @next_obj_num
      @next_obj_num += 1
      @updates[num] = [ 0, body.b ]
      "#{num} 0 R"
    end

    def add_stream(dict, stream_bytes)
      data = stream_bytes.b
      header = serialize_dict(dict.merge("/Length" => data.bytesize.to_s))
      add_object("#{header}\nstream\n#{data}\nendstream")
    end

    def overlay_pages(ext_gstate_ref:, xobject_ref:)
      catalog = resolve_dict(@root_ref).last
      pages_ref = catalog["/Pages"] or raise UnsupportedPDF, "Catalog missing /Pages"

      pages = collect_pages(pages_ref, nil)
      raise UnsupportedPDF, "Document has no pages" if pages.empty?

      wrap_start_ref = add_stream({}, "q\n")
      overlay_refs = {}

      pages.each do |num, gen, dict, inherited_res|
        gs_name = img_name = nil
        dict["/Resources"] = edit_dict(dict["/Resources"], fallback: inherited_res) do |resources|
          gs_name = add_resource(resources, "/ExtGState", "CancelStampGS", ext_gstate_ref)
          img_name = add_resource(resources, "/XObject", "CancelStampImg", xobject_ref)
        end

        overlay_ref = overlay_refs[[ gs_name, img_name ]] ||= add_stream(
          { "/Filter" => "/FlateDecode" },
          Zlib::Deflate.deflate("Q\n#{yield(gs_name, img_name)}")
        )
        refs = [ wrap_start_ref, *contents_refs(dict["/Contents"]), overlay_ref ]
        dict["/Contents"] = "[ #{refs.join(' ')} ]"
        @updates[num] = [ gen, serialize_dict(dict) ]
      end
    end

    def render
      out = @bytes.dup
      out << "\n" unless out.end_with?("\n", "\r")

      entries = @updates.sort.map do |num, (gen, body)|
        offset = out.bytesize
        out << "#{num} #{gen} obj\n#{body}\nendobj\n"
        [ num, offset, gen ]
      end

      xref_offset = out.bytesize
      out << "xref\n"
      entries.slice_when { |a, b| b[0] != a[0] + 1 }.each do |run|
        out << "#{run.first[0]} #{run.size}\n"
        run.each { |_, off, gen| out << format("%010d %05d n \n", off, gen) }
      end

      trailer = { "/Size" => @next_obj_num.to_s, "/Root" => @root_ref, "/Prev" => @prev_xref.to_s }
      trailer["/Info"] = @trailer["/Info"] if @trailer["/Info"]
      if @trailer["/ID"]
        first_id = parse_array(@trailer["/ID"]).first
        new_id = Digest::MD5.hexdigest("#{first_id}:#{xref_offset}:#{@next_obj_num}")
        trailer["/ID"] = "[ #{first_id} <#{new_id}> ]"
      end

      out << "trailer\n#{serialize_dict(trailer)}\nstartxref\n#{xref_offset}\n%%EOF\n"
    end

    private

    def parse_xref_chain
      tail = @bytes.byteslice(-1024, 1024) || @bytes
      match = tail.match(/startxref\s+(\d+)\s+%%EOF\s*\z/)
      raise UnsupportedPDF, "Missing startxref/%%EOF marker" unless match

      @prev_xref = offset = match[1].to_i
      visited = {}

      while offset
        raise UnsupportedPDF, "Cyclic /Prev xref chain at offset #{offset}" if visited[offset]
        visited[offset] = true

        trailer = parse_xref_section(offset)
        raise UnsupportedPDF, "Encrypted PDFs are not supported" if trailer.key?("/Encrypt")
        raise UnsupportedPDF, "Hybrid-reference PDFs (/XRefStm) are not supported" if trailer.key?("/XRefStm")

        @trailer = @trailer ? trailer.merge(@trailer) : trailer
        offset = trailer["/Prev"]&.to_i
      end

      @next_obj_num = @trailer["/Size"]&.to_i
      @root_ref = @trailer["/Root"]
      raise UnsupportedPDF, "Trailer missing /Size or /Root" unless @next_obj_num&.positive? && @root_ref&.match?(REF_RE)
    end

    def parse_xref_section(offset)
      raise UnsupportedPDF, "Invalid xref offset #{offset}" if offset <= 0 || offset >= @bytes.bytesize

      s = StringScanner.new(@bytes)
      s.pos = offset
      skip_ws(s)
      raise UnsupportedPDF, "Cross-reference streams are not supported" if s.check(/\d+\s+\d+\s+obj\b/)
      raise UnsupportedPDF, "Expected classic xref table at offset #{offset}" unless s.scan(/xref(?=\s)/)

      loop do
        skip_ws(s)
        break if s.scan(/trailer(?=\s|<<)/)
        raise UnsupportedPDF, "Malformed xref subsection at offset #{s.pos}" unless s.scan(/(\d+)\s+(\d+)/)

        first = s[1].to_i
        s[2].to_i.times do |i|
          skip_ws(s)
          raise UnsupportedPDF, "Malformed xref entry at offset #{s.pos}" unless s.scan(/(\d+)\s+(\d+)\s+([nf])/)

          @xref[first + i] ||= (s[3] == "n" ? [ s[1].to_i, s[2].to_i ] : :free)
        end
      end

      parse_dict(read_value(s))
    end

    def collect_pages(ref, inherited_res, pages = [])
      num, gen, dict = resolve_dict(ref)
      case dict["/Type"]
      when "/Pages"
        kids = dict["/Kids"] or raise UnsupportedPDF, "Pages node #{num} missing /Kids"
        kids = resolve_object(kids).last if kids.match?(REF_RE)
        node_res = dict["/Resources"] || inherited_res
        parse_array(kids).each { |kid| collect_pages(kid, node_res, pages) }
      when "/Page"
        pages << [ num, gen, dict, inherited_res ]
      else
        raise UnsupportedPDF, "Unexpected page tree node /Type #{dict['/Type'].inspect} in object #{num}"
      end
      pages
    end

    def add_resource(resources, key, base, target_ref)
      name = nil
      resources[key] = edit_dict(resources[key]) do |dict|
        name = unique_name(dict, base, target_ref)
        dict["/#{name}"] = target_ref
      end
      name
    end

    def edit_dict(raw, fallback: nil)
      if raw&.match?(REF_RE)
        num, gen, dict = resolve_dict(raw)
        yield dict
        @updates[num] = [ gen, serialize_dict(dict) ]
        raw
      else
        source = raw || fallback
        dict = source ? (source.match?(REF_RE) ? resolve_dict(source).last : parse_dict(source)) : {}
        yield dict
        serialize_dict(dict)
      end
    end

    def unique_name(dict, base, target_ref)
      return base if !dict.key?("/#{base}") || dict["/#{base}"] == target_ref

      n = 1
      n += 1 while dict.key?("/#{base}#{n}") && dict["/#{base}#{n}"] != target_ref
      "#{base}#{n}"
    end

    def contents_refs(raw)
      return [] unless raw
      return parse_array(raw).flat_map { |item| contents_refs(item) } if raw.start_with?("[")

      body = resolve_object(raw).last
      body.start_with?("[") ? contents_refs(body) : [ raw ]
    end

    def resolve_dict(ref)
      num, gen, body = resolve_object(ref)
      dict = parse_dict(body)
      raise UnsupportedPDF, "Object streams (/ObjStm) are not supported" if dict["/Type"] == "/ObjStm"

      [ num, gen, dict ]
    end

    def resolve_object(ref)
      match = ref.match(REF_RE) or raise UnsupportedPDF, "Invalid indirect reference: #{ref.inspect}"
      num = match[1].to_i
      gen = match[2].to_i
      return [ num, *@updates[num] ] if @updates.key?(num)

      entry = @xref[num]
      raise UnsupportedPDF, "Object #{num} not found in classic xref table (may be in an /ObjStm)" unless entry.is_a?(Array)

      s = StringScanner.new(@bytes)
      s.pos = entry[0]
      skip_ws(s)
      raise UnsupportedPDF, "Expected #{num} #{gen} obj at offset #{entry[0]}" unless s.scan(/#{num}\s+#{gen}\s+obj(?=\s|<<|\[|\(|<|\/)/)

      [ num, gen, read_value(s) ]
    end

    def parse_dict(raw)
      tokens = parse_list(raw, /<</, />>/, "dictionary")
      raise UnsupportedPDF, "Malformed PDF dictionary" if tokens.size.odd?

      tokens.each_slice(2).to_h do |key, value|
        raise UnsupportedPDF, "Expected PDF name key, got #{key.inspect}" unless key.start_with?("/")
        [ key, value ]
      end
    end

    def parse_array(raw)
      parse_list(raw, /\[/, /\]/, "array")
    end

    def parse_list(raw, open_re, close_re, label)
      s = StringScanner.new(raw)
      skip_ws(s)
      raise UnsupportedPDF, "Expected PDF #{label}" unless s.scan(open_re)

      scan_delimited(s, close_re, label)
    end

    def scan_delimited(s, close_re, label)
      items = []
      loop do
        skip_ws(s)
        return items if s.scan(close_re)
        raise UnsupportedPDF, "Unterminated PDF #{label}" if s.eos?

        items << read_value(s)
      end
    end

    def read_value(s)
      skip_ws(s)
      start = s.pos
      if s.scan(/<</)
        scan_delimited(s, />>/, "dictionary")
      elsif s.scan(/\[/)
        scan_delimited(s, /\]/, "array")
      elsif s.scan(/\(/)
        depth = 1
        while depth > 0
          raise UnsupportedPDF, "Unterminated PDF string" if s.eos?

          case s.getch
          when "\\" then s.getch
          when "(" then depth += 1
          when ")" then depth -= 1
          end
        end
      elsif s.scan(/<[^>]*>|\/[^\s\/\[\]<>()%]*|\d+\s+\d+\s+R(?=[\s\/\[\]<>()%]|\z)|[^\s\/\[\]<>()%]+/)
      else
        raise UnsupportedPDF, "Unexpected PDF token at offset #{s.pos}"
      end
      s.string.byteslice(start, s.pos - start)
    end

    def skip_ws(s)
      s.skip(/(?:[\s\0]+|%[^\r\n]*)+/)
    end

    def serialize_dict(dict)
      "<< #{dict.map { |k, v| "#{k} #{v}" }.join(' ')} >>"
    end
  end
end
