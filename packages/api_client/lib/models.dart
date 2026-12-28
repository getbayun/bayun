// SPDX-License-Identifier: MPL-2.0

/// The types of the Bayun API, without anything that calls the server.
///
/// Every part of the app may use them. Only its `data` folder may use
/// `api_client.dart` (ADR-0081).
library;

export 'src/generated/exports.dart'
    hide
        AccountClient,
        AdministrationClient,
        CatalogueClient,
        DevicesClient,
        HttpRequestOptions,
        ReadingClient,
        ServerClient;
