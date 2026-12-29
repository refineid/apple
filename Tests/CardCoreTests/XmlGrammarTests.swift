// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// XML 1.0 sections 2.2, 2.3, 2.8, 2.9 and 4.3.3.
internal struct XmlGrammarTests {
  private static func document(_ text: String) throws -> XmlDocument {
    try XmlDocument(Data(text.utf8))
  }

  @Test("Consume exactly one optional UTF-8 signature at the very beginning")
  internal func byteOrderMark() throws {
    let signature = WireHex.data("EFBBBF")
    let xml = Data(#"<?xml version="1.0" encoding="utf-8" standalone="no"?><r/>"#.utf8)
    let encoded = signature + xml
    let prefixed = Data("unused".utf8) + encoded
    for bytes in [xml, encoded, prefixed.suffix(encoded.count)] {
      let document = try XmlDocument(bytes)
      #expect(document.root.localName == "r")
    }
    for bytes in [signature + encoded, Data(" ".utf8) + encoded, signature.dropLast() + xml] {
      #expect(throws: XmlReadError.self) { try XmlDocument(bytes) }
    }
    for payload in ["\u{FEFF}", "&#xFEFF;"] {
      let literal = try Self.document("<r a='\(payload)'>\(payload)</r>")
      #expect(literal.root.text.utf8.elementsEqual(signature))
      let value = try #require(literal.root.attribute("a"))
      #expect(value.utf8.elementsEqual(signature))
      let bytes = XmlCanonicalizer.canonicalize(literal.root, method: .exclusive, omitting: nil)
      #expect(bytes == Data("<r a=\"\u{FEFF}\">\u{FEFF}</r>".utf8))
    }
  }

  @Test("The declaration has a version, then optional encoding and standalone fields")
  internal func declaration() throws {
    for declaration in [
      "version='1.0'", "version='1.0' standalone='yes'", "version='1.0' encoding='UTF-8'",
    ] {
      _ = try Self.document("<?xml \(declaration)?><root/>")
    }
    for declaration in [
      "", "version='x'", "version='1.'", "version='2.0'", "version='1.\u{661}'",
      "encoding='UTF-8'", "version='1.0' version='1.0'", "version='1.0' standalone='true'",
      "version='1.0' encoding='UTF-8' encoding='utf-8'",
      "version='1.0' standalone='yes' standalone='no'",
      "version='1.0' standalone='no' encoding='UTF-8'",
    ] {
      #expect(throws: XmlReadError.self) { try Self.document("<?xml \(declaration)?><root/>") }
    }
  }

  @Test("Name-start and continuation are Unicode scalar properties")
  internal func names() throws {
    for name in ["_a", "a\u{301}", "\u{C0}", "a\u{B7}", "\u{10000}", "\u{EFFFF}"] {
      let document = try Self.document("<\(name)/>")
      #expect(document.root.localName.utf8.elementsEqual(name.utf8))
    }
    for name in ["1r", "\u{301}r", "\u{B7}r", "\u{D7}", "\u{F0000}", "\u{FFFE}", "r\u{37E}"] {
      #expect(throws: XmlReadError.self) { try Self.document("<\(name)/>") }
      #expect(throws: XmlReadError.self) { try Self.document("<r \(name)='a'/>") }
      #expect(throws: XmlReadError.self) { try Self.document("<?\(name)?><r/>") }
    }
  }

  @Test("Character data and numeric references share the same XML Char grammar")
  internal func characterBoundaries() throws {
    let literal = "\u{FFFD}\u{10FFFF}"
    let escaped = "&#xFFFD;&#x10FFFF;"
    for valid in [literal, escaped] {
      let root = try Self.document("<r a='\(valid)'>\(valid)</r>").root
      #expect(root.text == literal)
      #expect(root.attribute("a") == literal)
    }
    for invalid in ["\u{1}", "\u{FFFE}", "\u{FFFF}", "&#1;", "&#xFFFE;", "&#xFFFF;", "&#x110000;"] {
      #expect(throws: XmlReadError.self) { try Self.document("<r>\(invalid)</r>") }
      #expect(throws: XmlReadError.self) { try Self.document("<r a='\(invalid)'/>") }
    }
  }

  @Test("A normalized spelling cannot supply an undeclared namespace prefix")
  internal func undeclaredPrefix() {
    let binding = "xmlns:\u{E9}='urn:test'"
    let xml = "xmlns:xml='http://www.w3.org/XML/1998/namespace'"
    for invalid in [
      "<e\u{301}:r \(binding)/>", "<r \(binding) e\u{301}:a='a'/>",
      "<r \(xml) \(xml)/>", "<?p:target?><r/>",
      "<r xmlns:x='urn:test' xmlns:y='urn:test' x:a='x' y:a='y'/>",
    ] {
      #expect(throws: XmlReadError.self) { try Self.document(invalid) }
    }
  }

  @Test("Distinct valid prefixes and attribute spellings survive canonical rendering")
  internal func prefixSpelling() throws {
    let first = "e\u{301}"
    let second = "\u{E9}"
    let bindings = "xmlns:\(first)=\"urn:a\" xmlns:\(second)=\"urn:b\""
    let attributes = "\(first)=\"a\" \(second)=\"b\" \(second):c=\"c\""
    let start = "<\(first):r \(bindings) \(attributes)>"
    let source = start + "</\(first):r>"
    let element = try Self.document(source).root
    #expect(element.matches("urn:a", "r"))
    #expect(element.attribute(first) == "a")
    #expect(element.attribute(second) == "b")
    for mode in [XmlCanonicalization.exclusive, .inclusive] {
      let data = XmlCanonicalizer.canonicalize(element, method: mode, omitting: nil)
      #expect(data == Data(source.utf8))
    }
    let list = try #require(
      XmlCanonicalization.InclusivePrefixes(prefixList: first + "\r\n" + second))
    #expect(list.prefixes.map { Data($0.utf8) } == [Data(first.utf8), Data(second.utf8)])
    #expect(XmlCanonicalization.InclusivePrefixes(prefixList: "p \u{301}") == nil)
  }

  @Test("A change of URI spelling on a child requires a new namespace binding")
  internal func namespaceSpelling() throws {
    let source = "<p:r xmlns:p=\"urn:\u{E9}\"><p:c xmlns:p=\"urn:e\u{301}\"></p:c></p:r>"
    let root = try Self.document(source).root
    #expect(root.child("urn:e\u{301}", "c") != nil)
    #expect(root.child("urn:\u{E9}", "c") == nil)
    let data = XmlCanonicalizer.canonicalize(root, method: .exclusive, omitting: nil)
    #expect(data == Data(source.utf8))
  }

  @Test("Different scalar sequences are independent XML identifiers")
  internal func identifierSpelling() throws {
    let source = "<r><a Id='&#xE9;'/><b Id='e&#x301;'/></r>"
    let document = try Self.document(source)
    #expect(document.element(withId: "\u{E9}")?.localName == "a")
    #expect(document.element(withId: "e\u{301}")?.localName == "b")
    let one = try Self.document("<r Id='&#xE9;'/>")
    #expect(one.element(withId: "e\u{301}") == nil)
    #expect(throws: XmlReadError.self) {
      try Self.document("<r Id='&#xE9;'><child Id='\u{E9}'/></r>")
    }
  }

  @Test("Attribute order is by the bytes of the namespace URI before the local name")
  internal func namespaceOrder() throws {
    let bindings = "xmlns:p=\"urn:\u{E9}\" xmlns:q=\"urn:e\u{301}\""
    let source = "<r \(bindings) p:a='first' q:z='second'/>"
    let root = try Self.document(source).root
    let expected = "<r \(bindings) q:z=\"second\" p:a=\"first\"></r>"
    let data = XmlCanonicalizer.canonicalize(root, method: .inclusive, omitting: nil)
    #expect(data == Data(expected.utf8))
  }

  @Test("Qualified names are two separately valid names with matching spelling")
  internal func qualified() throws {
    let xml = try Self.document("<p:\u{E9} xmlns:p='urn:test'/>")
    #expect(xml.root.localName == "\u{E9}")
    for text in [
      "<r:/>", "<:r/>", "<p:r:x xmlns:p='urn:test'/>", "<p:\u{301}r xmlns:p='urn:test'/>",
      "<\u{E9}></e\u{301}>", "<\u{E9}:r xmlns:\u{E9}='urn:test'></e\u{301}:r>",
    ] {
      #expect(throws: XmlReadError.self) { try Self.document(text) }
    }
  }
}
