// SPDX-License-Identifier: MPL-2.0

// The generated code uses these for the named types of the API that are a
// simple value, such as an ID. swagger_parser.yaml has the list. The names say
// everything, so they need no documentation.
// ignore_for_file: public_member_api_docs

String textFromJson(String json) => json;

String textToJson(String text) => text;

DateTime momentFromJson(String json) => DateTime.parse(json).toUtc();

String momentToJson(DateTime moment) => moment.toUtc().toIso8601String();
