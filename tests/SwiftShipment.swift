import Foundation

final class SwiftShipment: NSObject, NAPGeneratedService {
    /// @NAP shipment.lookup|查询物流|keyword,period|status|app,ai,appIntent
    @objc(nap_lookupShipment:completion:)
    func nap_lookupShipment(_ input: [String: String], completion: @escaping NAPCompletion) {
        completion(["status": input["keyword"] == "耳机" ? "运输中" : "未找到订单"], nil)
    }
}
