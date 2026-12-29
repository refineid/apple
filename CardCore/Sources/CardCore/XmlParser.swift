// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One pass over a document's UTF-8 bytes into `XmlDocument.Element`s.
///
/// The markup is ASCII, so the scan runs over bytes; character data is
/// decoded where it is collected, and every character is checked
/// against the XML `Char` production (XML 1.0 section 2.2).
internal struct XmlParser {
  /// A name as written: optional prefix and local part.
  internal struct QualifiedName {
    /// The part before the colon.
    internal let prefix: String?

    /// The part after it, or the whole name.
    internal let localName: String
  }

  /// An attribute as written, before namespace resolution.
  internal struct RawAttribute {
    /// The name.
    internal let name: QualifiedName

    /// The normalised value.
    internal let value: String
  }

  /// Deepest element nesting accepted.
  ///
  /// A signature file nests about ten levels deep and a trusted list
  /// about twelve; the bound keeps the recursive canonicaliser's stack
  /// small whatever the input.
  internal static let maximumDepth = 128

  /// Most nodes a document may hold: elements, text runs, comments and
  /// processing instructions together.
  ///
  /// The same bound as refineid-core's reader; it keeps a hostile
  /// document from growing the tree without limit.
  internal static let maximumNodes = 1 << 18

  /// Opens an XML declaration (XML 1.0 section 2.8).
  internal static let xmlDeclarationOpen = Data("<?xml".utf8)

  /// Opens a document type declaration (XML 1.0 section 2.8).
  internal static let doctypeOpen = Data("<!DOCTYPE".utf8)

  /// Opens a comment (XML 1.0 section 2.5).
  internal static let commentOpen = Data("<!--".utf8)

  /// Closes a comment.
  internal static let commentClose = Data("-->".utf8)

  /// Opens a CDATA section (XML 1.0 section 2.7).
  internal static let cdataOpen = Data("<![CDATA[".utf8)

  /// Closes a CDATA section.
  internal static let cdataClose = Data("]]>".utf8)

  /// Opens a processing instruction (XML 1.0 section 2.6).
  internal static let instructionOpen = Data("<?".utf8)

  /// Closes a processing instruction or the XML declaration.
  internal static let instructionClose = Data("?>".utf8)

  /// Opens an end tag (XML 1.0 section 3.1).
  internal static let endTagOpen = Data("</".utf8)

  /// Closes an empty-element tag (XML 1.0 section 3.1).
  internal static let emptyTagClose = Data("/>".utf8)

  /// The encoding name the XML declaration may carry (XML 1.0 section
  /// 4.3.3).
  internal static let encodingUtf8 = "UTF-8"

  /// Prefix of a hexadecimal character reference (XML 1.0 section 4.1).
  internal static let hexadecimalReferencePrefix = "#x"

  /// Prefix of a decimal character reference.
  internal static let decimalReferencePrefix = "#"

  /// The XML whitespace bytes (XML 1.0 section 2.3 production 3).
  internal static let whitespace: Set<UInt8> = [
    UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"),
  ]

  internal static let tagOpen = UInt8(ascii: "<")
  internal static let tagClose = UInt8(ascii: ">")
  internal static let ampersand = UInt8(ascii: "&")
  internal static let semicolon = UInt8(ascii: ";")
  internal static let equals = UInt8(ascii: "=")
  internal static let colon = UInt8(ascii: ":")
  internal static let carriageReturn = UInt8(ascii: "\r")
  internal static let lineFeed = UInt8(ascii: "\n")
  internal static let tab = UInt8(ascii: "\t")
  internal static let space = UInt8(ascii: " ")
  internal static let doubleQuote = UInt8(ascii: "\"")
  internal static let singleQuote = UInt8(ascii: "'")
  /// The whole source, indexed from zero.
  internal let bytes: Data

  /// The byte offset of the next unread byte.
  internal var position = 0

  /// The elements parsed so far.
  internal var elements: [XmlDocument.Element] = []

  /// The open elements, innermost last.
  internal var open: [Int] = []

  /// Every `Id` attribute value seen so far.
  internal var identifiers: Set<Data> = []

  /// Nodes created so far, bounded by `maximumNodes`.
  internal var nodes = 0

  /// The next unread byte.
  internal var peek: UInt8? {
    position < bytes.count ? bytes[position] : nil
  }

  /// Whether the whole source has been read.
  internal var isAtEnd: Bool { position >= bytes.count }

  /// A parser at the start of `bytes`, which are copied so they index
  /// from zero.
  internal init(bytes: Data) {
    self.bytes = Data(bytes)
  }

  /// Every element of `source`, in document order.
  ///
  /// Throws `XmlReadError` when the bytes are not UTF-8, not
  /// well-formed, use a refused feature, or exceed the bounds.
  internal static func parse(_ source: Data) throws -> [XmlDocument.Element] {
    guard String(validating: source, as: UTF8.self) != nil else { throw XmlReadError.notUtf8 }
    var parser = Self(bytes: source)
    return try parser.document()
  }

  /// Whether `token` occurs in `bytes` at `offset`; the first byte is
  /// compared alone because almost every offset of a list fails on it.
  private static func occurs(_ token: Data, in bytes: Data, at offset: Int) -> Bool {
    guard offset < bytes.count, bytes[offset] == token.first else { return false }
    return bytes[offset...].starts(with: token)
  }

  /// End-of-line handling (XML 1.0 section 2.11): CR LF and a lone CR
  /// both become LF.
  internal static func normalisedLineEnds(_ text: String) -> String {
    text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
  }

  /// Decode a fragment without consuming a leading U+FEFF.
  ///
  /// The document prolog alone handles an encoding signature. The
  /// encoding-aware Foundation initializer also strips it at the
  /// beginning of a text node or attribute, changing the XML payload.
  internal static func validated(_ slice: Data) throws -> String {
    guard
      let text = String(validating: slice, as: UTF8.self),
      text.unicodeScalars.allSatisfy(XmlValues.isCharacter)
    else {
      throw XmlReadError.malformed("character outside the XML Char set")
    }
    return text
  }

  /// Whether the unread bytes start with `token`.
  internal func at(_ token: Data) -> Bool {
    Self.occurs(token, in: bytes, at: position)
  }

  /// Consumes `token` if the unread bytes start with it.
  internal mutating func eat(_ token: Data) -> Bool {
    guard at(token) else { return false }
    position += token.count
    return true
  }

  /// Consumes `token` or fails with `what`.
  internal mutating func expect(_ token: Data, _ what: String) throws {
    guard eat(token) else { throw XmlReadError.malformed(what) }
  }

  /// Consumes XML whitespace and reports whether there was any.
  internal mutating func skipWhitespace() -> Bool {
    let start = position
    while let byte = peek, Self.whitespace.contains(byte) {
      position += 1
    }
    return position != start
  }

  /// Consumes the bytes up to `close` and `close` itself, returning the
  /// bytes before it.
  internal mutating func until(_ close: Data, _ what: String) throws -> Data {
    var offset = position
    while offset + close.count <= bytes.count {
      if Self.occurs(close, in: bytes, at: offset) {
        let body = bytes[position..<offset]
        position = offset + close.count
        return body
      }
      offset += 1
    }
    throw XmlReadError.malformed(what)
  }

  /// Read one NCName, leaving a namespace separator for qualifiedName().
  ///
  /// Scan ASCII punctuation on the wire, then validate decoded scalars.
  /// A UTF-8 continuation byte alone carries no evidence of a name.
  internal mutating func nameToken() throws -> String {
    let start = position
    while let byte = peek {
      let scalar = Unicode.Scalar(byte)
      if scalar.isASCII, !XmlValues.continuesName(scalar) { break }
      position += 1
    }
    guard let token = String(validating: bytes[start..<position], as: UTF8.self),
      XmlValues.isNamePart(token)
    else { throw XmlReadError.malformed("name expected") }
    return token
  }

  /// A QName consists of one NCName or a prefix and local NCName
  /// separated by exactly one colon (Namespaces in XML 1.0 section 4).
  internal mutating func qualifiedName() throws -> QualifiedName {
    let first = try nameToken()
    guard peek == Self.colon else { return QualifiedName(prefix: nil, localName: first) }
    position += 1
    let local = try nameToken()
    guard peek != Self.colon else {
      throw XmlReadError.malformed("name with more than one colon")
    }
    return QualifiedName(prefix: first, localName: local)
  }

  /// Counts one more node against `maximumNodes`.
  internal mutating func countNode() throws {
    nodes += 1
    guard nodes <= Self.maximumNodes else { throw XmlReadError.tooManyNodes }
  }
}
