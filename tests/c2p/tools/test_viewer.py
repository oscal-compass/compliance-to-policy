# -*- mode:python; coding:utf-8 -*-

# Copyright 2026 IBM Corporation
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
# http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""The viewer has to render anything C2P writes, and any valid Assessment Results.

Subject reasons, observations, subjects and control implementations are all optional, so each
of them can be missing from a document the viewer is given.
"""

import json
import pathlib

from trestle.oscal.component import ComponentDefinition

from c2p.framework.c2p import C2P
from c2p.framework.models.c2p_config import C2PConfig, ComplianceOscal
from c2p.framework.models.pvp_result import PVPResult
from c2p.tools.viewer import viewer

TEST_DATA = pathlib.Path('tests/data/framework/c2p')
COMPONENT_DEFINITION_TEST_DATA = TEST_DATA / 'component-definition.json'


def pvp_result() -> PVPResult:
    return PVPResult.parse_obj(json.load((TEST_DATA / 'pvp-result.json').open('r')))


def assessment_results(result: PVPResult):
    c2p_config = C2PConfig()
    c2p_config.compliance = ComplianceOscal()
    c2p_config.compliance.component_definition = COMPONENT_DEFINITION_TEST_DATA.as_posix()
    c2p_config.pvp_name = 'OCM'
    c2p_config.result_title = 'TEST'
    c2p_config.result_description = 'TEST'
    c2p_config.pvp_result = result
    return C2P(c2p_config).result_to_oscal()


def component_definition() -> ComponentDefinition:
    return ComponentDefinition.oscal_read(COMPONENT_DEFINITION_TEST_DATA)


def test_renders_a_subject_without_a_reason():
    result = pvp_result()
    observation = next(o for o in result.observations_by_check if o.check_id == 'policy-high-scan')
    observation.subjects[0].reason = None

    rendered = viewer.render(assessment_results(result), component_definition())

    assert 'Cluster "cluster1"' in rendered
    assert rendered.count('Reason:') == 1


def test_renders_results_without_observations():
    ar = assessment_results(pvp_result())
    ar.results[0].observations = None

    rendered = viewer.render(ar, component_definition())

    assert 'Result of control cm-6' in rendered
    assert 'Subject UUID' not in rendered


def test_renders_an_observation_without_subjects():
    ar = assessment_results(pvp_result())
    for observation in ar.results[0].observations:
        observation.subjects = None

    rendered = viewer.render(ar, component_definition())

    assert 'No subjects found' in rendered


def test_renders_a_component_without_control_implementations():
    cdef = component_definition()
    component = next(c for c in cdef.components if c.type.lower() != 'validation')
    component.control_implementations = None

    rendered = viewer.render(assessment_results(pvp_result()), cdef)

    assert f'## Component: {component.title}' in rendered
    assert 'Result of control' not in rendered
