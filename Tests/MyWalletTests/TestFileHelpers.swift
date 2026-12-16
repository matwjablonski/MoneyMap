import Foundation
@testable import MyWallet

func decodedFile(_ data: Data) throws -> MoneyMapFile {
    try MoneyMapFile.decode(from: data).file
}

func decodedPersonal(_ data: Data) throws -> BudgetDocument {
    try decodedFile(data).personal
}
