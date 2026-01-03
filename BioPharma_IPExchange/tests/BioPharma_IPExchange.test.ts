import { describe, it, expect, beforeEach } from 'vitest';

// Mock Clarity contract interaction
class BioPharmaContract {
  constructor() {
    this.patents = new Map();
    this.licenses = new Map();
    this.humanitarianOrgs = new Map();
    this.patentNonce = 0;
    this.licenseNonce = 0;
    this.platformFee = 250; // 2.5%
    this.contractOwner = 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM';
  }

  registerPatent(params, sender) {
    if (params.licensePrice <= 0) return { error: 'err-invalid-price' };
    if (params.humanitarianPrice <= 0) return { error: 'err-invalid-price' };
    if (params.humanitarianPrice > params.licensePrice) return { error: 'err-invalid-price' };
    
    this.patentNonce++;
    const patentId = this.patentNonce;
    
    this.patents.set(patentId, {
      patentId,
      owner: sender,
      patentName: params.patentName,
      drugName: params.drugName,
      therapeuticArea: params.therapeuticArea,
      description: params.description,
      licensePrice: params.licensePrice,
      humanitarianPrice: params.humanitarianPrice,
      royaltyPercentage: params.royaltyPercentage,
      status: 1, // active
      createdAt: params.createdTimestamp,
      totalLicenses: 0,
      totalRevenue: 0
    });
    
    return { success: patentId };
  }

  purchaseLicense(params, sender) {
    const patent = this.patents.get(params.patentId);
    if (!patent) return { error: 'err-not-found' };
    if (patent.status !== 1) return { error: 'err-patent-not-active' };
    if (params.durationDays <= 0) return { error: 'err-invalid-duration' };
    
    const isHumanitarian = this.humanitarianOrgs.get(sender)?.approved || false;
    const effectivePrice = isHumanitarian ? patent.humanitarianPrice : patent.licensePrice;
    const platformFee = Math.floor((effectivePrice * this.platformFee) / 10000);
    const ownerPayment = effectivePrice - platformFee;
    
    this.licenseNonce++;
    const licenseId = this.licenseNonce;
    
    const endTimestamp = params.startTimestamp + (params.durationDays * 86400);
    
    this.licenses.set(licenseId, {
      licenseId,
      patentId: params.patentId,
      licensee: sender,
      licenseType: params.licenseType,
      pricePaid: effectivePrice,
      durationDays: params.durationDays,
      startTimestamp: params.startTimestamp,
      endTimestamp,
      isActive: true,
      revenueShared: 0
    });
    
    patent.totalLicenses++;
    patent.totalRevenue += ownerPayment;
    
    return { success: licenseId };
  }

  shareRevenue(params, sender) {
    const license = this.licenses.get(params.licenseId);
    if (!license) return { error: 'err-not-found' };
    if (license.licensee !== sender) return { error: 'err-unauthorized' };
    
    const isValid = license.isActive && 
                   license.startTimestamp <= params.currentTimestamp &&
                   license.endTimestamp >= params.currentTimestamp;
    if (!isValid) return { error: 'err-license-expired' };
    
    const patent = this.patents.get(license.patentId);
    const royaltyAmount = Math.floor((params.revenueAmount * patent.royaltyPercentage) / 10000);
    const platformFee = Math.floor((royaltyAmount * this.platformFee) / 10000);
    const ownerPayment = royaltyAmount - platformFee;
    
    license.revenueShared += royaltyAmount;
    patent.totalRevenue += ownerPayment;
    
    return { success: royaltyAmount };
  }

  approveHumanitarianOrg(params, sender) {
    if (sender !== this.contractOwner) return { error: 'err-owner-only' };
    
    this.humanitarianOrgs.set(params.organization, {
      approved: true,
      approvalTimestamp: params.approvalTimestamp,
      country: params.country
    });
    
    return { success: true };
  }

  getPatent(patentId) {
    return this.patents.get(patentId) || null;
  }

  getLicense(licenseId) {
    return this.licenses.get(licenseId) || null;
  }

  isHumanitarianOrganization(org) {
    return this.humanitarianOrgs.get(org)?.approved || false;
  }
}

describe('BioPharma IP Exchange', () => {
  let contract;
  let patentOwner;
  let licensee;
  let humanitarianOrg;
  let contractOwner;

  beforeEach(() => {
    contract = new BioPharmaContract();
    patentOwner = 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM';
    licensee = 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG';
    humanitarianOrg = 'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC';
    contractOwner = contract.contractOwner;
  });

  describe('Patent Registration', () => {
    it('should register a new patent successfully', () => {
      const result = contract.registerPatent({
        patentName: 'PATENT-001',
        drugName: 'Malaria Treatment X',
        therapeuticArea: 'Infectious Disease',
        description: 'Novel antimalarial compound',
        licensePrice: 1000000,
        humanitarianPrice: 100000,
        royaltyPercentage: 500, // 5%
        createdTimestamp: 1704326400
      }, patentOwner);

      expect(result.success).toBe(1);
      
      const patent = contract.getPatent(1);
      expect(patent).toBeDefined();
      expect(patent.drugName).toBe('Malaria Treatment X');
      expect(patent.licensePrice).toBe(1000000);
      expect(patent.humanitarianPrice).toBe(100000);
      expect(patent.owner).toBe(patentOwner);
    });

    it('should reject patent with invalid pricing', () => {
      const result = contract.registerPatent({
        patentName: 'PATENT-002',
        drugName: 'Invalid Drug',
        therapeuticArea: 'Oncology',
        description: 'Test drug',
        licensePrice: 1000000,
        humanitarianPrice: 2000000, // Higher than license price
        royaltyPercentage: 500,
        createdTimestamp: 1704326400
      }, patentOwner);

      expect(result.error).toBe('err-invalid-price');
    });
  });

  describe('License Purchase', () => {
    beforeEach(() => {
      contract.registerPatent({
        patentName: 'PATENT-001',
        drugName: 'Cancer Drug Y',
        therapeuticArea: 'Oncology',
        description: 'Breakthrough cancer treatment',
        licensePrice: 5000000,
        humanitarianPrice: 500000,
        royaltyPercentage: 750, // 7.5%
        createdTimestamp: 1704326400
      }, patentOwner);
    });

    it('should purchase license at standard price', () => {
      const result = contract.purchaseLicense({
        patentId: 1,
        licenseType: 2, // non-exclusive
        durationDays: 365,
        startTimestamp: 1704326400
      }, licensee);

      expect(result.success).toBe(1);
      
      const license = contract.getLicense(1);
      expect(license).toBeDefined();
      expect(license.pricePaid).toBe(5000000);
      expect(license.licensee).toBe(licensee);
      expect(license.durationDays).toBe(365);
    });

    it('should purchase license at humanitarian price', () => {
      // Approve humanitarian organization
      contract.approveHumanitarianOrg({
        organization: humanitarianOrg,
        country: 'Kenya',
        approvalTimestamp: 1704326400
      }, contractOwner);

      const result = contract.purchaseLicense({
        patentId: 1,
        licenseType: 3, // humanitarian
        durationDays: 365,
        startTimestamp: 1704326400
      }, humanitarianOrg);

      expect(result.success).toBe(1);
      
      const license = contract.getLicense(1);
      expect(license.pricePaid).toBe(500000); // Humanitarian price
    });

    it('should reject purchase of non-existent patent', () => {
      const result = contract.purchaseLicense({
        patentId: 999,
        licenseType: 2,
        durationDays: 365,
        startTimestamp: 1704326400
      }, licensee);

      expect(result.error).toBe('err-not-found');
    });
  });

  describe('Revenue Sharing', () => {
    beforeEach(() => {
      contract.registerPatent({
        patentName: 'PATENT-001',
        drugName: 'HIV Treatment Z',
        therapeuticArea: 'Infectious Disease',
        description: 'Antiretroviral therapy',
        licensePrice: 3000000,
        humanitarianPrice: 300000,
        royaltyPercentage: 1000, // 10%
        createdTimestamp: 1704326400
      }, patentOwner);

      contract.purchaseLicense({
        patentId: 1,
        licenseType: 2,
        durationDays: 365,
        startTimestamp: 1704326400
      }, licensee);
    });

    it('should share revenue successfully', () => {
      const result = contract.shareRevenue({
        licenseId: 1,
        revenueAmount: 10000000,
        currentTimestamp: 1704412800 // Within license period
      }, licensee);

      expect(result.success).toBe(1000000); // 10% of 10M
      
      const license = contract.getLicense(1);
      expect(license.revenueShared).toBe(1000000);
    });

    it('should reject revenue sharing from unauthorized user', () => {
      const result = contract.shareRevenue({
        licenseId: 1,
        revenueAmount: 10000000,
        currentTimestamp: 1704412800
      }, patentOwner); // Not the licensee

      expect(result.error).toBe('err-unauthorized');
    });

    it('should reject revenue sharing for expired license', () => {
      const result = contract.shareRevenue({
        licenseId: 1,
        revenueAmount: 10000000,
        currentTimestamp: 1735948800 // After 1 year
      }, licensee);

      expect(result.error).toBe('err-license-expired');
    });
  });

  describe('Humanitarian Organizations', () => {
    it('should approve humanitarian organization', () => {
      const result = contract.approveHumanitarianOrg({
        organization: humanitarianOrg,
        country: 'Uganda',
        approvalTimestamp: 1704326400
      }, contractOwner);

      expect(result.success).toBe(true);
      expect(contract.isHumanitarianOrganization(humanitarianOrg)).toBe(true);
    });

    it('should reject approval from non-owner', () => {
      const result = contract.approveHumanitarianOrg({
        organization: humanitarianOrg,
        country: 'Uganda',
        approvalTimestamp: 1704326400
      }, licensee);

      expect(result.error).toBe('err-owner-only');
    });
  });

  describe('Patent Revenue Tracking', () => {
    it('should track total revenue correctly', () => {
      contract.registerPatent({
        patentName: 'PATENT-001',
        drugName: 'Diabetes Drug',
        therapeuticArea: 'Endocrinology',
        description: 'Insulin alternative',
        licensePrice: 2000000,
        humanitarianPrice: 200000,
        royaltyPercentage: 500,
        createdTimestamp: 1704326400
      }, patentOwner);

      // First license purchase
      contract.purchaseLicense({
        patentId: 1,
        licenseType: 2,
        durationDays: 365,
        startTimestamp: 1704326400
      }, licensee);

      const patent = contract.getPatent(1);
      
      // Check revenue after license purchase (minus platform fee)
      const platformFee = Math.floor((2000000 * 250) / 10000);
      const expectedRevenue = 2000000 - platformFee;
      
      expect(patent.totalRevenue).toBe(expectedRevenue);
      expect(patent.totalLicenses).toBe(1);
    });
  });
});