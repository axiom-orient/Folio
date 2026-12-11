"""Check Folio's generated KnowledgeGraphExportTests fixture with two RDF engines."""

import json
import re
import sys
from pathlib import Path

from pyoxigraph import RdfFormat, Store
from rdflib import Graph

QUERY = """
PREFIX f: <urn:folio:export:v1:>
PREFIX skos: <http://www.w3.org/2004/02/skos/core#>
SELECT DISTINCT ?kind ?subject ?object WHERE {
  VALUES ?kind { f:Claim f:DerivedRelation }
  ?record a ?kind ;
          f:subject ?subject ;
          f:predicate ?predicate ;
          f:object ?object .
  ?predicate f:correspondingPredicate skos:broader .
}
"""


def main(fixture: Path) -> None:
    data = fixture.read_bytes()
    if not re.search(rb'"@version"\s*:\s*1\.1(?=\s*[,}])', data):
        raise ValueError("Expected the numeric JSON-LD version token 1.1")
    resources = json.loads(data)["@graph"]
    nodes = {r["recordID"]: r["@id"] for r in resources if r["@type"] == "KnowledgeNode"}
    vocabulary = "urn:folio:export:v1:"
    expected = {
        (vocabulary + "Claim", nodes["a"], nodes["b"]),
        (vocabulary + "Claim", nodes["b"], nodes["c"]),
        (vocabulary + "DerivedRelation", nodes["a"], nodes["c"]),
    }
    graph = Graph().parse(data=data, format="json-ld")
    store = Store()
    store.load(input=data, format=RdfFormat.JSON_LD)
    rdflib_rows = {tuple(map(str, row)) for row in graph.query(QUERY)}
    oxigraph_rows = {tuple(row[key].value for key in ("kind", "subject", "object")) for row in store.query(QUERY)}
    if rdflib_rows != expected or oxigraph_rows != expected:
        raise ValueError(f"Unexpected relation sets. RDFLib {rdflib_rows!r}, Oxigraph {oxigraph_rows!r}")
    proof = """
    PREFIX f: <urn:folio:export:v1:>
    SELECT DISTINCT ?assertion WHERE { ?relation a f:DerivedRelation ; f:proof/f:assertion ?assertion . }
    """
    premise_ids = {r["@id"] for r in resources if r.get("recordID") in {"ab", "bc"}}
    if {str(row[0]) for row in graph.query(proof)} != premise_ids or {
        row["assertion"].value for row in store.query(proof)
    } != premise_ids:
        raise ValueError("The calculated relation must preserve both direct premises.")
    bare = "ASK { ?subject <http://www.w3.org/2004/02/skos/core#broader> ?object }"
    if bool(graph.query(bare)) or bool(store.query(bare)):
        raise ValueError("A claim must remain an attributed resource.")
    print(f"Verified {len(expected)} relationships with RDFLib and Oxigraph ({len(graph)} RDF triples).")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 Tools/verify_knowledge_jsonld.py <exported-fixture.jsonld>")
    main(Path(sys.argv[1]))
