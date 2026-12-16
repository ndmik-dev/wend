import Foundation
import WendCore

FileHandle.standardError.write(Data("usage: wend <command>\n".utf8))
exit(64)
