/// The highest Entry revision this device has opened. It outlives locks and
/// restarts and is deleted only with the account's local data, so a server
/// that serves an older revision later cannot get it sealed again.
abstract interface class EntryRevisionFloors {
  Future<BigInt?> floorOf(String vaultId, String entryId);

  /// Raises the floor of each Entry to its revision; never lowers one.
  Future<void> raise(String vaultId, Map<String, String> revisions);
}
